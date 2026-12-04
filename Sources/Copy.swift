import Foundation

enum Copy: String, CaseIterable {
    case appName
    case builtInDisplay
    case brightnessRules
    case restoreWhenNoRule
    case lidClose
    case active
    case lidPrerequisite
    case removeDisplayRule
    case removeRule
    case addExternalDisplay
    case connectDisplayFirst
    case add
    case addDisplay
    case launchAtLogin
    case connectedActive
    case connected
    case disconnected
    case checkingDisplay
    case approveLogin
    case loginChangeFailed
    case brightnessUnavailable
    case waitingForRules
    case noEnabledRules
    case brightnessZero
    case adjustingBrightness
    case restoringBrightness
    case waitingForDisplay
    case manageRules
    case dimOnLidClose
    case quit
    case brightnessReadFailed
    case brightnessWriteFailed
    case unnamedDisplay

    var text: String {
        Bundle.main.localizedString(forKey: rawValue, value: nil, table: nil)
    }

    func with(_ argument: String) -> String {
        String(format: text, locale: Locale.current, argument)
    }
}
