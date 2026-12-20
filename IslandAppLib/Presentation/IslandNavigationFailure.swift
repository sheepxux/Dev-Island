import Foundation
import IslandCore

/// Recovery copy describes only the local handoff failure. It does not claim
/// that any session moved, completed, or accepted a pending response.
enum IslandNavigationFailure: Equatable {
    case nativeApp(String)
    case session(source: String)

    func title(language: DevIslandLanguage) -> String {
        switch self {
        case .nativeApp: return L10n.string("Unable to open app", language: language)
        case .session: return L10n.string("Unable to open session", language: language)
        }
    }

    func message(language: DevIslandLanguage) -> String {
        switch self {
        case .nativeApp(let name):
            return L10n.format("Open %@ from Applications, then try again.", language: language, name)
        case .session(let source):
            let name = source == "manus" ? "Manus"
                : LocalAgentRegistry.descriptor(for: source)?.displayName
                    ?? source.replacingOccurrences(of: "-", with: " ").capitalized
            return L10n.format("Open %@ directly, then select this session.", language: language, name)
        }
    }
}
