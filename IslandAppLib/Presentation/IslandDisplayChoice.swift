import AppKit

/// Display › Display (contract v7.2.110): which display the island sits
/// on.
///
/// Vibe Island has a "display" row in the same place, showing "main
/// display" (hands-on, 2026-12-02). What else its menu offers was not
/// seen, so the options here are this project's own: the main display, or
/// one of the displays connected now, by name.
///
/// A display is remembered by the identifier macOS keeps for it across
/// restarts and ports, with its name beside it for when it is unplugged.
/// Both stay in this Mac's preferences and go nowhere else.
enum IslandDisplayChoice: Equatable, Sendable {
    /// The display macOS calls the main one: the first in its list, the
    /// one the others are arranged around.
    case main
    case display(uuid: String)

    static let key = "island.appearance.display"
    /// The chosen display's name, kept so the menu can still name it while
    /// it is not connected.
    static let nameKey = "island.appearance.displayName"
    static let mainValue = "main"

    /// Anything that is not a display's identifier means the main display.
    init(storedValue: String?) {
        let value = storedValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let uuid = UUID(uuidString: value) {
            self = .display(uuid: uuid.uuidString)
        } else {
            self = .main
        }
    }

    var storedValue: String {
        switch self {
        case .main: Self.mainValue
        case .display(let uuid): uuid
        }
    }

    static func stored(in defaults: UserDefaults = .standard) -> IslandDisplayChoice {
        IslandDisplayChoice(storedValue: defaults.string(forKey: key))
    }

    /// Which of the connected displays the island goes on, as an index
    /// into macOS's list (main display first): the chosen one while it is
    /// connected, else the main display. Nil only with no display at all.
    func index(among uuids: [String?]) -> Int? {
        guard !uuids.isEmpty else { return nil }
        if case .display(let uuid) = self, let found = uuids.firstIndex(of: uuid) { return found }
        return 0
    }
}

/// A display connected now, as the menu lists it.
struct IslandDisplay: Equatable, Identifiable, Sendable {
    var uuid: String
    var name: String
    var id: String { uuid }

    /// Two displays of the same model get a number after the second's
    /// name, so the menu never has two rows that read the same.
    static func named(_ entries: [(uuid: String, name: String)]) -> [IslandDisplay] {
        var seen: [String: Int] = [:]
        return entries.map { entry in
            let count = (seen[entry.name] ?? 0) + 1
            seen[entry.name] = count
            return IslandDisplay(uuid: entry.uuid, name: count == 1 ? entry.name : "\(entry.name) (\(count))")
        }
    }
}

/// One row of Display › Display's menu.
struct IslandDisplayOption: Equatable, Identifiable, Sendable {
    enum Title: Equatable, Sendable {
        case main
        case named(String)
        /// The chosen display while it is unplugged.
        case notConnected(String?)
    }

    /// What choosing the row stores.
    var value: String
    var title: Title
    var id: String { value }

    /// The main display, then every connected display by name, then the
    /// chosen display if it is not among them: the menu always has a row
    /// for what is stored.
    static func all(connected: [IslandDisplay], choice: IslandDisplayChoice,
                    storedName: String?) -> [IslandDisplayOption] {
        var options = [IslandDisplayOption(value: IslandDisplayChoice.mainValue, title: .main)]
        options += connected.map { IslandDisplayOption(value: $0.uuid, title: .named($0.name)) }
        if case .display(let uuid) = choice, !connected.contains(where: { $0.uuid == uuid }) {
            let name = storedName?.trimmingCharacters(in: .whitespacesAndNewlines)
            options.append(IslandDisplayOption(value: uuid,
                                               title: .notConnected(name?.isEmpty == false ? name : nil)))
        }
        return options
    }
}

/// The displays connected to this Mac, read from AppKit when asked.
enum IslandDisplays {
    /// The identifier macOS keeps for a display across restarts.
    static func uuid(of screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    static func connected(_ screens: [NSScreen] = NSScreen.screens) -> [IslandDisplay] {
        IslandDisplay.named(screens.compactMap { screen in
            uuid(of: screen).map { (uuid: $0, name: screen.localizedName) }
        })
    }

    /// The screen the island is on under the given choice.
    static func screen(for choice: IslandDisplayChoice = .stored(),
                       among screens: [NSScreen] = NSScreen.screens) -> NSScreen? {
        choice.index(among: screens.map(uuid(of:))).map { screens[$0] }
    }
}
