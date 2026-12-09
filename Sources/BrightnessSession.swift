import Foundation

struct SavedBrightness: Codable, Equatable {
    let display: UUID
    let value: Float
}

final class BrightnessSession {
    private let hardware: BrightnessHardware
    private let recoveryFile: URL
    private(set) var saved: SavedBrightness?
    // すでに0%の状態で減光ルールが有効になった場合、途中の一時的な輝度変化を元の値として保存しない。
    private var zeroBaselinePanel: UUID?

    init(hardware: BrightnessHardware, recoveryFile: URL) {
        self.hardware = hardware
        self.recoveryFile = recoveryFile
        if let data = try? Data(contentsOf: recoveryFile),
           let entry = try? JSONDecoder().decode(SavedBrightness.self, from: data),
           (0...1).contains(entry.value) {
            saved = entry
        }
    }

    // 描画できない間は現在値や書き込み結果を確定せず、開いたあとに復元する。
    func synchronize(dim: Bool) throws -> Outcome {
        if !dim {
            zeroBaselinePanel = nil
            if saved == nil { return .ready }
        }
        guard let panel = hardware.builtInPanel(), panel.canAdjustBrightness else {
            return .waitingForDisplay
        }

        let current = try hardware.read(panel)
        if dim {
            if let saved {
                guard saved.display == panel.uuid else { return .waitingForDisplay }
            } else if let zeroBaselinePanel {
                guard zeroBaselinePanel == panel.uuid else { return .waitingForDisplay }
            } else {
                if current == 0 {
                    zeroBaselinePanel = panel.uuid
                    return .dimmed
                }
                let entry = SavedBrightness(display: panel.uuid, value: current)
                try FileManager.default.createDirectory(
                    at: recoveryFile.deletingLastPathComponent(),
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                try JSONEncoder().encode(entry).write(to: recoveryFile, options: .atomic)
                saved = entry
            }

            if current == 0 { return .dimmed }
            try hardware.write(0, to: panel)
            return .verifying
        }

        guard let saved, saved.display == panel.uuid else { return .waitingForDisplay }
        if abs(current - saved.value) > 0.002 {
            try hardware.write(saved.value, to: panel)
            return .verifying
        }

        do {
            try FileManager.default.removeItem(at: recoveryFile)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError {
            // バックアップがすでに消えている場合も、輝度の確認を優先する。
        }
        self.saved = nil
        return .ready
    }

    // 終了時は復元を一度試し、反映を確認する前に終了した場合は次回起動に引き継ぐ。
    func restoreBeforeQuit() {
        _ = try? synchronize(dim: false)
    }

    enum Outcome: Equatable {
        case ready
        case dimmed
        case verifying
        case waitingForDisplay
    }
}
