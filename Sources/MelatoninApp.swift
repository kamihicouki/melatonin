import AppKit
import OSLog
import ServiceManagement
import SwiftUI

final class MelatoninModel: ObservableObject {
    @Published private(set) var rules: BrightnessRules
    @Published private(set) var connected: [ExternalDisplay] = []
    @Published private(set) var activity = BrightnessRules.Activity()
    @Published private(set) var message = Copy.checkingDisplay.text
    @Published private(set) var dimmed = false
    @Published private(set) var loginEnabled = false

    private let defaults = UserDefaults.standard
    private let sensor = LidSensor()
    private let hardware = DisplayServicesHardware()
    private let brightness: BrightnessSession
    private let logger = Logger(subsystem: "jp.solutus.melatonin", category: "brightness")
    private let retryDelays: [TimeInterval] = [0.25, 0.5, 1, 2, 4, 8]
    private let enforcementCooldown: TimeInterval = 0.05
    private let observedGuardInterval: TimeInterval = 2.0
    private let fallbackGuardInterval: TimeInterval = 0.5
    private var retryTimer: Timer?
    private var topologyTimer: Timer?
    private var guardTimer: Timer?
    private var lastEnforcementWrite: TimeInterval = 0
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var isSleeping = false

    init() {
        if let data = defaults.data(forKey: "brightnessRules"),
           let saved = try? JSONDecoder().decode(BrightnessRules.self, from: data) {
            rules = saved
        } else {
            rules = BrightnessRules(lidEnabled: defaults.bool(forKey: "automaticallyDim"))
        }

        let settings = URL.applicationSupportDirectory.appending(path: "Melatonin", directoryHint: .isDirectory)
        brightness = BrightnessSession(
            hardware: hardware,
            recoveryFile: settings.appending(path: "restore.json")
        )

        loginEnabled = SMAppService.mainApp.status == .enabled
        sensor.onChange = { [weak self] in self?.refresh() }
        hardware.onBrightnessChange = { [weak self] in self?.brightnessChanged() }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.willSleepNotification, on: workspace) { [weak self] in
            self?.isSleeping = true
            self?.topologyTimer?.invalidate()
            self?.topologyTimer = nil
            self?.retryTimer?.invalidate()
            self?.retryTimer = nil
            self?.stopMonitoringBrightness()
        }
        observe(NSWorkspace.didWakeNotification, on: workspace) { [weak self] in
            self?.isSleeping = false
            self?.topologyChanged()
        }
        observe(NSWorkspace.screensDidWakeNotification, on: workspace) { [weak self] in
            self?.topologyChanged()
        }
        observe(NSApplication.didChangeScreenParametersNotification, on: .default) { [weak self] in
            self?.topologyChanged()
        }
        observe(NSApplication.didBecomeActiveNotification, on: .default) { [weak self] in
            self?.loginEnabled = SMAppService.mainApp.status == .enabled
        }
        observe(NSApplication.willTerminateNotification, on: .default) { [weak self] in
            self?.stopMonitoringBrightness()
            self?.brightness.restoreBeforeQuit()
        }
        updateDisplays()
    }

    deinit {
        retryTimer?.invalidate()
        topologyTimer?.invalidate()
        stopMonitoringBrightness()
        for (center, observer) in observers { center.removeObserver(observer) }
    }

    var unconfiguredDisplays: [ExternalDisplay] {
        connected.filter { candidate in
            !rules.external.contains { rule in
                rule.display.id == candidate.id
                    || (rule.display.hasSameSerial(as: candidate)
                        && connected.filter { rule.display.hasSameSerial(as: $0) }.count == 1)
            }
        }
    }

    func displayLabel(_ display: ExternalDisplay) -> String {
        guard !display.name.isEmpty, connected.filter({ $0.name == display.name }).count > 1 else { return display.label }
        return "\(display.label) · \(display.shortID)"
    }

    func setLidEnabled(_ value: Bool) {
        rules.lidEnabled = value
        saveRules()
    }

    func addDisplay(_ choice: ExternalDisplay) {
        guard let display = unconfiguredDisplays.first(where: { $0.id == choice.id }) else { return }
        let duplicates = connected.filter { display.hasSameSerial(as: $0) }.count > 1
        let identity = ExternalDisplay(
            id: display.id,
            name: display.name.isEmpty ? "" : displayLabel(display),
            vendor: display.vendor,
            model: display.model,
            serial: duplicates ? 0 : display.serial
        )
        rules.external.append(ExternalDisplayRule(display: identity))
        saveRules()
    }

    func setDisplayRuleEnabled(_ id: UUID, to value: Bool) {
        guard let index = rules.external.firstIndex(where: { $0.id == id }) else { return }
        rules.external[index].isEnabled = value
        saveRules()
    }

    func removeDisplayRule(_ id: UUID) {
        rules.external.removeAll { $0.id == id }
        saveRules()
    }

    func setLoginEnabled(_ value: Bool) {
        do {
            if value {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginEnabled = SMAppService.mainApp.status == .enabled
            if value && !loginEnabled {
                message = Copy.approveLogin.text
            }
        } catch {
            loginEnabled = SMAppService.mainApp.status == .enabled
            message = Copy.loginChangeFailed.text
        }
    }

    private func observe(_ name: Notification.Name, on center: NotificationCenter, action: @escaping () -> Void) {
        let observer = center.addObserver(forName: name, object: nil, queue: .main) { _ in action() }
        observers.append((center, observer))
    }

    private func saveRules() {
        if let data = try? JSONEncoder().encode(rules) {
            defaults.set(data, forKey: "brightnessRules")
        }
        refresh()
    }

    private func topologyChanged() {
        guard !isSleeping else { return }
        retryTimer?.invalidate()
        retryTimer = nil
        topologyTimer?.invalidate()
        stopMonitoringBrightness()
        // ドックの再認識で画面構成が連続して変わることがある。
        topologyTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            self?.topologyTimer = nil
            self?.updateDisplays()
        }
    }

    private func updateDisplays() {
        if let current = connectedExternalDisplays() { connected = current }
        refresh()
    }

    private func refresh() {
        retryTimer?.invalidate()
        retryTimer = nil
        guard !isSleeping, topologyTimer == nil else { return }
        let current = rules.active(
            lidClosed: sensor.listening ? sensor.closed : nil,
            sleepDisabled: sensor.systemSleepDisabled,
            connected: connected
        )
        if activity != current { activity = current }
        updateBrightnessMonitoring()
        apply(attempt: 0)
    }

    // 減光ルールが適用されている間は内蔵画面の輝度変化を監視し、外部画面と同期して明るくなっても0%を維持する。
    private func updateBrightnessMonitoring() {
        guard activity.isDimming, !isSleeping, topologyTimer == nil, hardware.available else {
            stopMonitoringBrightness()
            return
        }
        let observing = hardware.observeBrightness(of: hardware.builtInPanel())
        let interval = observing ? observedGuardInterval : fallbackGuardInterval
        if let guardTimer, guardTimer.isValid, abs(guardTimer.timeInterval - interval) < 0.01 {
            return
        }
        guardTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.enforceDimmingIfNeeded(allowThrottle: false)
        }
        timer.tolerance = interval * 0.2
        guardTimer = timer
    }

    private func stopMonitoringBrightness() {
        guardTimer?.invalidate()
        guardTimer = nil
        hardware.stopObserving()
    }

    private func brightnessChanged() {
        enforceDimmingIfNeeded(allowThrottle: true)
    }

    private func enforceDimmingIfNeeded(allowThrottle: Bool) {
        guard activity.isDimming, !isSleeping, topologyTimer == nil, hardware.available else { return }
        guard let panel = hardware.builtInPanel(), panel.canAdjustBrightness else {
            updateBrightnessMonitoring()
            return
        }
        updateBrightnessMonitoring()

        guard let current = try? hardware.read(panel) else { return }
        if current == 0 {
            if !dimmed || retryTimer != nil {
                apply(attempt: 0)
            }
            return
        }

        if allowThrottle {
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastEnforcementWrite < enforcementCooldown {
                if retryTimer == nil {
                    retry(attempt: 0)
                }
                return
            }
        }

        apply(attempt: 0)
    }

    private func apply(attempt: Int) {
        retryTimer?.invalidate()
        retryTimer = nil
        guard hardware.available else {
            message = Copy.brightnessUnavailable.text
            return
        }
        let dim = activity.isDimming

        do {
            let wasRestoring = brightness.saved != nil
            switch try brightness.synchronize(dim: dim) {
            case .ready:
                if wasRestoring { logger.info("内蔵画面の元の輝度を復元") }
                message = rules.lidEnabled || rules.external.contains(where: \.isEnabled)
                    ? Copy.waitingForRules.text : Copy.noEnabledRules.text
                dimmed = false
            case .dimmed:
                if !dimmed { logger.info("内蔵画面の輝度0%を確認") }
                message = Copy.brightnessZero.text
                dimmed = true
            case .verifying:
                if dim {
                    lastEnforcementWrite = ProcessInfo.processInfo.systemUptime
                }
                message = dim ? Copy.adjustingBrightness.text : Copy.restoringBrightness.text
                if attempt < retryDelays.count {
                    retry(attempt: attempt)
                } else {
                    message = Copy.waitingForDisplay.text
                }
            case .waitingForDisplay:
                message = dim ? Copy.adjustingBrightness.text : Copy.restoringBrightness.text
                if attempt < retryDelays.count {
                    retry(attempt: attempt)
                } else {
                    message = Copy.waitingForDisplay.text
                }
            }
        } catch {
            logger.error("輝度調整: \(error.localizedDescription, privacy: .public)")
            message = error.localizedDescription
            if attempt < retryDelays.count { retry(attempt: attempt) }
        }
    }

    private func retry(attempt: Int) {
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: retryDelays[attempt], repeats: false) { [weak self] _ in
            self?.retryTimer = nil
            self?.apply(attempt: attempt + 1)
        }
    }
}

struct MelatoninMenu: View {
    @ObservedObject var model: MelatoninModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.message)
        Divider()
        Button(Copy.manageRules.text) {
            openWindow(id: "rules")
            NSApp.activate(ignoringOtherApps: true)
        }
        Toggle(Copy.dimOnLidClose.text, isOn: Binding(
            get: { model.rules.lidEnabled },
            set: model.setLidEnabled
        ))
        Divider()
        Button(Copy.quit.text) { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}

@main
struct MelatoninApp: App {
    @StateObject private var model = MelatoninModel()

    var body: some Scene {
        Window(Copy.appName.text, id: "rules") {
            RulesView(model: model)
        }
        .defaultSize(width: 500, height: 360)
        .windowResizability(.contentMinSize)

        MenuBarExtra(Copy.appName.text, systemImage: model.dimmed ? "moon.fill" : "moon") {
            MelatoninMenu(model: model)
        }
    }
}
