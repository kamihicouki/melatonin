import Foundation

@main
struct BrightnessSessionTests {
    private final class SimulatedHardware: BrightnessHardware {
        let available = true
        var panelID = UUID()
        var drawable = true
        var value: Float = 0.25
        var writeError = false
        var writes: [Float] = []

        func builtInPanel() -> Panel? { Panel(id: 1, uuid: panelID, canAdjustBrightness: drawable) }
        func read(_ panel: Panel) throws -> Float { value }

        func write(_ value: Float, to panel: Panel) throws {
            if writeError { throw HardwareError.write(-1) }
            writes.append(value)
            self.value = value
        }
    }

    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var recovery: URL { directory.appending(path: "restore.json") }

    static func main() throws {
        try run("閉じる・開く・重複通知") { try $0.testCloseReopenAndDuplicateNotifications() }
        try run("再起動時の復元と対象画面の照合") { try $0.testRestartRecoversOriginalValueAndAvoidsWritingAnotherPanel() }
        try run("画面スリープ・書き込み失敗時の復元") { try $0.testSleepingDisplayIsDeferredAndWriteFailureKeepsOriginalValue() }
        try run("減光中に外部から輝度変更されても0%へ戻し元の値を維持") { try $0.testReDimsAfterExternalBrightnessChangeKeepsOriginalValue() }
        try run("0%開始後の輝度変更では元の値として誤保存しない") { try $0.testReDimsFromZeroBaselineWithoutRecordingBumpedValue() }
        try run("選択した外部画面だけを識別") { try $0.testOnlySelectedExternalDisplayMatches() }
        try run("複数条件の解除まで0%を保持") { try $0.testOverlappingRulesRestoreOnlyAfterFinalCondition() }
        try run("無効なルールと再起動後の設定") { try $0.testDisabledRulesAndPersistence() }
        try run("0.2の保存済みルールを読み込み") { try $0.testExistingRules() }
        try verifyTranslations(at: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
    }

    private static func run(_ name: String, test: (Self) throws -> Void) throws {
        let suite = Self()
        defer {
            if FileManager.default.fileExists(atPath: suite.directory.path) {
                try? FileManager.default.removeItem(at: suite.directory)
            }
        }
        try test(suite)
        print("PASS \(name)")
    }

    func testCloseReopenAndDuplicateNotifications() throws {
        let hardware = SimulatedHardware()
        let session = BrightnessSession(hardware: hardware, recoveryFile: recovery)
        try expectEqual(try session.synchronize(dim: true), .verifying)
        try expectEqual(try session.synchronize(dim: true), .dimmed)
        try expectEqual(session.saved?.value, 0.25)
        try expectEqual(try session.synchronize(dim: false), .verifying)
        try expectEqual(try session.synchronize(dim: false), .ready)
        try expectEqual(hardware.writes, [0, 0.25])
        expectFalse(FileManager.default.fileExists(atPath: recovery.path))
    }

    func testRestartRecoversOriginalValueAndAvoidsWritingAnotherPanel() throws {
        let hardware = SimulatedHardware()
        let session = BrightnessSession(hardware: hardware, recoveryFile: recovery)
        let originalID = hardware.panelID
        _ = try session.synchronize(dim: true)

        let restarted = BrightnessSession(hardware: hardware, recoveryFile: recovery)
        hardware.panelID = UUID()
        try expectEqual(try restarted.synchronize(dim: false), .waitingForDisplay)
        try expectEqual(hardware.writes, [0])
        hardware.panelID = originalID
        try expectEqual(try restarted.synchronize(dim: false), .verifying)
        try expectEqual(try restarted.synchronize(dim: false), .ready)
        try expectEqual(hardware.writes, [0, 0.25])
    }

    func testSleepingDisplayIsDeferredAndWriteFailureKeepsOriginalValue() throws {
        let hardware = SimulatedHardware()
        let session = BrightnessSession(hardware: hardware, recoveryFile: recovery)
        hardware.drawable = false
        try expectEqual(try session.synchronize(dim: true), .waitingForDisplay)
        expectNil(session.saved)
        hardware.drawable = true
        hardware.writeError = true
        try expectWriteFailure { _ = try session.synchronize(dim: true) }
        try expectEqual(session.saved?.value, 0.25)
        hardware.writeError = false
        try expectEqual(try session.synchronize(dim: true), .verifying)
        hardware.drawable = false
        try expectEqual(try session.synchronize(dim: false), .waitingForDisplay)
        try expectEqual(hardware.writes, [0])
        hardware.drawable = true
        try expectEqual(try session.synchronize(dim: false), .verifying)
        try expectEqual(try session.synchronize(dim: false), .ready)
        try expectEqual(hardware.writes, [0, 0.25])
    }

    func testReDimsAfterExternalBrightnessChangeKeepsOriginalValue() throws {
        let hardware = SimulatedHardware()
        let session = BrightnessSession(hardware: hardware, recoveryFile: recovery)
        try expectEqual(try session.synchronize(dim: true), .verifying)
        try expectEqual(try session.synchronize(dim: true), .dimmed)
        try expectEqual(session.saved?.value, 0.25)

        // 外部ディスプレイとの輝度同期などで内蔵画面が明るくなった状態を再現する。
        hardware.value = 0.6
        try expectEqual(try session.synchronize(dim: true), .verifying)
        try expectEqual(try session.synchronize(dim: true), .dimmed)
        try expectEqual(session.saved?.value, 0.25)

        try expectEqual(try session.synchronize(dim: false), .verifying)
        try expectEqual(try session.synchronize(dim: false), .ready)
        try expectEqual(hardware.writes, [0, 0, 0.25])
        try expectEqual(hardware.value, 0.25)
    }

    func testReDimsFromZeroBaselineWithoutRecordingBumpedValue() throws {
        let hardware = SimulatedHardware()
        hardware.value = 0
        let session = BrightnessSession(hardware: hardware, recoveryFile: recovery)

        try expectEqual(try session.synchronize(dim: true), .dimmed)
        expectNil(session.saved)

        hardware.value = 0.4
        try expectEqual(try session.synchronize(dim: true), .verifying)
        try expectEqual(try session.synchronize(dim: true), .dimmed)
        expectNil(session.saved)
        try expectEqual(hardware.writes, [0])

        try expectEqual(try session.synchronize(dim: false), .ready)
        try expectEqual(hardware.writes, [0])
        try expectEqual(hardware.value, 0)

        // ルール解除後にユーザーが輝度を上げてから再度ルール適用したときは新しい値を保存する。
        hardware.value = 0.5
        try expectEqual(try session.synchronize(dim: true), .verifying)
        try expectEqual(session.saved?.value, 0.5)
    }

    func testOnlySelectedExternalDisplayMatches() throws {
        let chosen = monitor(serial: 123)
        let identicalModel = monitor(serial: 456)
        let differentPort = monitor(serial: 123)
        try expectEqual(chosen.isConnected(in: [identicalModel]), false)
        try expectEqual(chosen.isConnected(in: [differentPort, identicalModel]), true)
        try expectEqual(chosen.isConnected(in: [differentPort, monitor(serial: 123)]), false)
        try expectEqual(chosen.isConnected(in: [chosen, differentPort]), true)
        let withoutSerial = monitor(serial: 0)
        try expectEqual(withoutSerial.isConnected(in: [monitor(serial: 0)]), false)
        try expectEqual(withoutSerial.isConnected(in: [withoutSerial]), true)
    }

    func testOverlappingRulesRestoreOnlyAfterFinalCondition() throws {
        let primary = monitor(serial: 123)
        let secondary = monitor(serial: 456)
        let rules = BrightnessRules(lidEnabled: true, external: [
            ExternalDisplayRule(display: primary),
            ExternalDisplayRule(display: secondary)
        ])
        let hardware = SimulatedHardware()
        let session = BrightnessSession(hardware: hardware, recoveryFile: recovery)

        func evaluate(lidClosed: Bool, connected: [ExternalDisplay]) throws -> BrightnessSession.Outcome {
            let active = rules.active(lidClosed: lidClosed, sleepDisabled: true, connected: connected)
            return try session.synchronize(dim: active.isDimming)
        }
        try expectEqual(try evaluate(lidClosed: false, connected: [primary]), .verifying)
        try expectEqual(try evaluate(lidClosed: true, connected: [primary, secondary]), .dimmed)
        try expectEqual(try evaluate(lidClosed: false, connected: [secondary]), .dimmed)
        try expectEqual(try evaluate(lidClosed: false, connected: []), .verifying)
        try expectEqual(try evaluate(lidClosed: false, connected: []), .ready)
        try expectEqual(hardware.writes, [0, 0.25])
    }

    func testDisabledRulesAndPersistence() throws {
        let primary = monitor(serial: 123)
        let disabled = monitor(serial: 456)
        let initial = BrightnessRules(lidEnabled: true, external: [
            ExternalDisplayRule(display: primary),
            ExternalDisplayRule(display: disabled, isEnabled: false)
        ])
        let data = try JSONEncoder().encode(initial)
        let rules = try JSONDecoder().decode(BrightnessRules.self, from: data)
        let sleepAllowed = rules.active(lidClosed: true, sleepDisabled: false, connected: [disabled])
        let lidUnknown = rules.active(lidClosed: nil, sleepDisabled: false, connected: [primary])
        try expectEqual(sleepAllowed.isDimming, false)
        try expectEqual(lidUnknown.external, [initial.external[0].id])
    }

    func testExistingRules() throws {
        let data = Data("""
        {
          "lidEnabled": true,
          "external": [{
            "id": "11111111-1111-1111-1111-111111111111",
            "isEnabled": true,
            "display": {
              "id": "22222222-2222-2222-2222-222222222222",
              "name": "Sample monitor",
              "vendor": 123,
              "model": 456,
              "serial": 789
            }
          }]
        }
        """.utf8)
        let rules = try JSONDecoder().decode(BrightnessRules.self, from: data)
        try expectEqual(rules.lidEnabled, true)
        try expectEqual(rules.external[0].display.label, "Sample monitor")
        let connected = [rules.external[0].display]
        let active = rules.active(lidClosed: false, sleepDisabled: false, connected: connected)
        try expectEqual(active.external, [rules.external[0].id])
    }

    private static func verifyTranslations(at resourcePath: URL) throws {
        let keys = Set(Copy.allCases.map(\.rawValue))
        let formatted: Set<Copy> = [.removeDisplayRule, .addDisplay, .brightnessReadFailed, .brightnessWriteFailed, .unnamedDisplay]
        let locales = try FileManager.default.contentsOfDirectory(at: resourcePath, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "lproj" }
        precondition(locales.contains { $0.lastPathComponent == "en.lproj" })

        for directory in locales {
            let catalogURL = directory.appending(path: "Localizable.strings")
            let propertyList = try PropertyListSerialization.propertyList(from: Data(contentsOf: catalogURL), format: nil)
            guard let strings = propertyList as? [String: String] else { preconditionFailure(catalogURL.path) }
            precondition(Set(strings.keys) == keys, "翻訳キーが一致しません \(directory.lastPathComponent)")

            for item in Copy.allCases {
                let value = strings[item.rawValue] ?? ""
                precondition(!value.isEmpty && value != item.rawValue)
                if formatted.contains(item) {
                    precondition(value.components(separatedBy: "%@").count == 2)
                    precondition(!value.replacingOccurrences(of: "%@", with: "").contains("%"))
                }
            }
            let infoURL = directory.appending(path: "InfoPlist.strings")
            let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: infoURL), format: nil) as? [String: String]
            precondition(info?["CFBundleDisplayName"] == strings[Copy.appName.rawValue])
        }
        print("PASS \(locales.count)言語の翻訳キー・表示名・埋め込み文字列")
    }

    private func monitor(serial: UInt32) -> ExternalDisplay {
        ExternalDisplay(id: UUID(), name: "同一モデル", vendor: 123, model: 456, serial: serial)
    }
}


private func expectEqual<T: Equatable>(
    _ actual: @autoclosure () throws -> T, _ expected: T, line: UInt = #line
) throws {
    let value = try actual()
    precondition(value == expected, "行 \(line) の値 \(value) は期待値 \(expected) と異なります")
}

private func expectNil<T>(_ actual: T?, line: UInt = #line) {
    precondition(actual == nil, "行 \(line) の値が nil ではありません")
}

private func expectFalse(_ actual: Bool, line: UInt = #line) {
    precondition(!actual, "行 \(line) の値が true です")
}

private func expectWriteFailure(_ action: () throws -> Void) throws {
    do {
        try action()
        preconditionFailure("輝度の書き込みが成功しました")
    } catch HardwareError.write(-1) {
        return
    }
}
