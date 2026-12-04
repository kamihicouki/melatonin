import Foundation

struct ExternalDisplay: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let vendor: UInt32
    let model: UInt32
    let serial: UInt32

    var shortID: String { String(id.uuidString.suffix(4)) }

    var label: String {
        // 旧版で日本語の代替名が保存済みの場合も、現在の言語で表示する。
        name.isEmpty || name == "ディスプレイ · \(shortID)" ? Copy.unnamedDisplay.with(shortID) : name
    }

    func hasSameSerial(as other: Self) -> Bool {
        serial != 0 && serial != .max
            && vendor == other.vendor && model == other.model && serial == other.serial
    }

    func isConnected(in displays: [Self]) -> Bool {
        if displays.contains(where: { $0.id == id }) { return true }
        return displays.filter { hasSameSerial(as: $0) }.count == 1
    }
}

struct ExternalDisplayRule: Codable, Identifiable {
    var id = UUID()
    let display: ExternalDisplay
    var isEnabled = true
}

struct BrightnessRules: Codable {
    var lidEnabled = false
    var external: [ExternalDisplayRule] = []

    func active(lidClosed: Bool?, sleepDisabled: Bool, connected: [ExternalDisplay]) -> Activity {
        Activity(
            lid: lidEnabled && lidClosed == true && sleepDisabled,
            external: Set(external.compactMap { rule in
                rule.isEnabled && rule.display.isConnected(in: connected) ? rule.id : nil
            })
        )
    }

    struct Activity: Equatable {
        var lid = false
        var external: Set<UUID> = []

        var isDimming: Bool { lid || !external.isEmpty }
    }
}
