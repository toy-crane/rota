import Foundation

/// What the menu bar item is made of, chosen in the settings window's General tab.
public enum MenuBarContent: String, CaseIterable, Sendable {
    case icon, iconAndUsage

    public var title: String {
        switch self {
        case .icon: "아이콘만"
        case .iconAndUsage: "아이콘과 사용률"
        }
    }

    static let key = "menuBarContent"

    /// The saved choice; anything missing or unknown falls back to the icon and usage.
    public static func load(_ defaults: UserDefaults = .standard) -> MenuBarContent {
        defaults.string(forKey: key).flatMap(MenuBarContent.init) ?? .iconAndUsage
    }

    public func save(_ defaults: UserDefaults = .standard) { defaults.set(rawValue, forKey: Self.key) }
}

/// What the menu bar item shows. Kept free of UI code so the rules can be tested.
public enum MenuBarLabel: Hashable, Sendable {
    /// The rota icon alone.
    case icon
    /// A switch, or the app's own part of an account add, is in progress: the icon turns.
    case switching
    /// The icon and the signed-in account's 5H percent ("42%", "—" when unknown).
    /// `dimmed` when the value is not current: the last refresh failed, or none has succeeded yet.
    case usage(text: String, dimmed: Bool, accessibility: String)

    /// An add that is only waiting for the user to sign in (`waitingForSignIn`) is not the app working,
    /// so it shows the icon, not the spinner.
    public static func make(accounts: [SavedAccount], current: Identity?, usage: [String: UsageEntry],
                            phase: Phase, content: MenuBarContent = .iconAndUsage,
                            waitingForSignIn: Bool = false) -> MenuBarLabel {
        if phase == .adding, waitingForSignIn { return .icon }
        guard phase == .idle else { return .switching }
        guard content == .iconAndUsage, let current, accounts.contains(where: { $0.accountId == current.account }) else { return .icon }
        let entry = usage[current.account]
        // A failed refresh keeps the last usage received; it is dimmed until a refresh succeeds.
        guard let session = entry?.usage?.session else {
            return .usage(text: "—", dimmed: true, accessibility: "rota: 5H 사용률 모름")
        }
        let text = UsageText.percent(session.used)
        let dimmed = entry?.failure != nil
        return .usage(text: text, dimmed: dimmed, accessibility: "rota: 5H \(text)" + (dimmed ? ", 최신 아님" : ""))
    }
}
