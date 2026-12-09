import AppKit
import CoreGraphics
import IOKit

struct Panel {
    let id: CGDirectDisplayID
    let uuid: UUID

    let canAdjustBrightness: Bool
}

protocol BrightnessHardware {
    var available: Bool { get }
    func builtInPanel() -> Panel?
    func read(_ panel: Panel) throws -> Float
    func write(_ value: Float, to panel: Panel) throws
}

enum HardwareError: LocalizedError {
    case unavailable
    case read(Int32)
    case write(Int32)

    var errorDescription: String? {
        switch self {
        case .unavailable: return Copy.brightnessUnavailable.text
        case .read(let code): return Copy.brightnessReadFailed.with(String(code))
        case .write(let code): return Copy.brightnessWriteFailed.with(String(code))
        }
    }
}

// ストア外配布用。Apple Siliconでバックライトを操作する非公開API。
final class DisplayServicesHardware: BrightnessHardware {
    private typealias ReadBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias WriteBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias RegisterBrightnessNotifications =
        @convention(c) (CGDirectDisplayID, UnsafeMutableRawPointer?, CFNotificationCallback) -> Int32
    private typealias UnregisterBrightnessNotifications =
        @convention(c) (CGDirectDisplayID, UnsafeMutableRawPointer?) -> Int32

    private let framework: UnsafeMutableRawPointer?
    private let getBrightness: ReadBrightness?
    private let setBrightness: WriteBrightness?
    private let registerNotifications: RegisterBrightnessNotifications?
    private let unregisterNotifications: UnregisterBrightnessNotifications?
    private var observedDisplayID: CGDirectDisplayID?

    var onBrightnessChange: (() -> Void)?

    init() {
        framework = dlopen(
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
            RTLD_LOCAL | RTLD_NOW
        )
        if let framework {
            getBrightness = dlsym(framework, "DisplayServicesGetBrightness")
                .map { unsafeBitCast($0, to: ReadBrightness.self) }
            setBrightness = dlsym(framework, "DisplayServicesSetBrightness")
                .map { unsafeBitCast($0, to: WriteBrightness.self) }
            registerNotifications = dlsym(framework, "DisplayServicesRegisterForBrightnessChangeNotifications")
                .map { unsafeBitCast($0, to: RegisterBrightnessNotifications.self) }
            unregisterNotifications = dlsym(framework, "DisplayServicesUnregisterForBrightnessChangeNotifications")
                .map { unsafeBitCast($0, to: UnregisterBrightnessNotifications.self) }
        } else {
            getBrightness = nil
            setBrightness = nil
            registerNotifications = nil
            unregisterNotifications = nil
        }
    }

    deinit {
        stopObserving()
        if let framework { dlclose(framework) }
    }

    var available: Bool { getBrightness != nil && setBrightness != nil }

    func builtInPanel() -> Panel? {
        guard let ids = onlineDisplayIDs(),
              let id = ids.first(where: { CGDisplayIsBuiltin($0) != 0 }),
              let uuid = displayUUID(id) else { return nil }
        return Panel(
            id: id,
            uuid: uuid,
            canAdjustBrightness: CGDisplayIsAsleep(id) == 0
                && (CGDisplayIsActive(id) != 0 || CGDisplayIsInMirrorSet(id) != 0)
        )
    }

    func read(_ panel: Panel) throws -> Float {
        guard let getBrightness else { throw HardwareError.unavailable }
        var brightness: Float = -1
        let result = getBrightness(panel.id, &brightness)
        guard result == 0, (0...1).contains(brightness) else { throw HardwareError.read(result) }
        return brightness
    }

    func write(_ value: Float, to panel: Panel) throws {
        guard let setBrightness else { throw HardwareError.unavailable }
        let result = setBrightness(panel.id, value)
        guard result == 0 else { throw HardwareError.write(result) }
    }

    @discardableResult
    func observeBrightness(of panel: Panel?) -> Bool {
        guard let panel else {
            stopObserving()
            return false
        }
        if observedDisplayID == panel.id { return true }
        stopObserving()
        guard let registerNotifications else { return false }
        let observer = Unmanaged.passUnretained(self).toOpaque()
        let result = registerNotifications(panel.id, observer) { _, observer, _, _, _ in
            guard let observer else { return }
            let hardware = Unmanaged<DisplayServicesHardware>.fromOpaque(observer).takeUnretainedValue()
            DispatchQueue.main.async { [weak hardware] in
                hardware?.onBrightnessChange?()
            }
        }
        guard result == 0 else { return false }
        observedDisplayID = panel.id
        return true
    }

    func stopObserving() {
        guard let displayID = observedDisplayID else { return }
        observedDisplayID = nil
        _ = unregisterNotifications?(displayID, Unmanaged.passUnretained(self).toOpaque())
    }
}

// 画面IDは接続し直すと変わるため、ルールにはUUIDとハードウェア識別情報を保存する。
func connectedExternalDisplays() -> [ExternalDisplay]? {
    guard let ids = onlineDisplayIDs() else { return nil }
    let names = NSScreen.screens.reduce(into: [CGDirectDisplayID: String]()) { names, screen in
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return }
        names[number.uint32Value] = screen.localizedName
    }
    return ids.compactMap { id in
        guard CGDisplayIsBuiltin(id) == 0, let uuid = displayUUID(id) else { return nil }
        return ExternalDisplay(
            id: uuid,
            name: names[id] ?? "",
            vendor: CGDisplayVendorNumber(id),
            model: CGDisplayModelNumber(id),
            serial: CGDisplaySerialNumber(id)
        )
    }.sorted {
        let order = $0.label.localizedStandardCompare($1.label)
        return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
    }
}

private func onlineDisplayIDs() -> [CGDirectDisplayID]? {
    var count: UInt32 = 0
    guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return nil }
    if count == 0 { return [] }
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return nil }
    return Array(ids.prefix(Int(count)))
}

private func displayUUID(_ id: CGDirectDisplayID) -> UUID? {
    guard let raw = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
    return UUID(uuidString: CFUUIDCreateString(nil, raw) as String)
}

final class LidSensor {
    private let powerDomain: io_service_t
    private var port: IONotificationPortRef?
    private var notification: io_object_t = 0
    var onChange: (() -> Void)?
    private(set) var listening = false

    init() {
        powerDomain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard powerDomain != 0, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }

        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        listening = IOServiceAddInterestNotification(
            port, powerDomain, kIOGeneralInterest,
            { context, _, message, _ in
                guard message == LidStateMessage, let context else { return }
                Unmanaged<LidSensor>.fromOpaque(context).takeUnretainedValue().onChange?()
            },
            Unmanaged.passUnretained(self).toOpaque(),
            &notification
        ) == KERN_SUCCESS
    }

    deinit {
        if notification != 0 { IOObjectRelease(notification) }
        if let port { IONotificationPortDestroy(port) }
        if powerDomain != 0 { IOObjectRelease(powerDomain) }
    }

    var closed: Bool? { value("AppleClamshellState") }
    var systemSleepDisabled: Bool { value("SleepDisabled") == true }

    private func value(_ name: String) -> Bool? {
        guard powerDomain != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(powerDomain, name as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool
    }
}
