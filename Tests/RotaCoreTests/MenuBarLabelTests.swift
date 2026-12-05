import Foundation
import Testing
@testable import RotaCore

@Suite("Menu bar item")
struct MenuBarLabelTests {
    let org = ClaudeFixture.org
    let a = ClaudeFixture.a

    var accounts: [SavedAccount] {
        [SavedAccount(accountId: a, orgId: org, email: "toycrane1@example.com", orgName: "ODD", savedAt: 1,
                      signIn: SignIn(config: [:], cookieSchema: 24, cookies: []))]
    }

    func entry(_ session: Double?, failure: UsageFailure? = nil) -> UsageEntry {
        UsageEntry(usage: Usage(session: session.map { .init(used: $0, resetsAt: nil) }, week: .init(used: 18, resetsAt: nil)),
                   failure: failure)
    }

    func label(_ usage: [String: UsageEntry], phase: Phase = .idle, content: MenuBarContent = .iconAndUsage,
               current: String? = ClaudeFixture.a, waiting: Bool = false) -> MenuBarLabel {
        MenuBarLabel.make(accounts: accounts, current: current.map { Identity(account: $0, org: org) }, usage: usage,
                          phase: phase, content: content, waitingForSignIn: waiting)
    }

    // AC1: the icon and the signed-in account's 5H percent.
    @Test func showsTheSignedInAccountsSessionPercent() {
        #expect(label([a: entry(42)]) == .usage(text: "42%", dimmed: false, accessibility: "rota: 5H 42%"))
        #expect(label([a: entry(100)]) == .usage(text: "100%", dimmed: false, accessibility: "rota: 5H 100%"))
    }

    @Test func aFailedRefreshKeepsTheLastValueDimmed() {
        #expect(label([a: entry(42, failure: .offline)]) == .usage(text: "42%", dimmed: true, accessibility: "rota: 5H 42%, 최신 아님"))
        #expect(label([:]) == .usage(text: "—", dimmed: true, accessibility: "rota: 5H 사용률 모름"))
    }

    // Settings, General tab: "아이콘만" hides the number.
    @Test func iconOnlyHidesTheNumber() {
        #expect(label([a: entry(42)], content: .icon) == .icon)
    }

    // Spec: the icon turns during a switch; an add waiting for the person to sign in is not the app working.
    @Test func theIconTurnsWhileTheAppWorks() {
        #expect(label([a: entry(42)], phase: .switching(accountId: ClaudeFixture.b)) == .switching)
        #expect(label([a: entry(42)], phase: .adding) == .switching)
        #expect(label([a: entry(42)], phase: .adding, waiting: true) == .icon)
    }

    @Test func unsavedOrSignedOutShowsTheIcon() {
        #expect(label([a: entry(42)], current: nil) == .icon)
        #expect(label([a: entry(42)], current: ClaudeFixture.b) == .icon)
    }

    @Test func theChoiceIsKeptAndDefaultsToIconAndUsage() throws {
        let defaults = try #require(UserDefaults(suiteName: "rota-tests-\(UUID().uuidString)"))
        #expect(MenuBarContent.load(defaults) == .iconAndUsage)
        MenuBarContent.icon.save(defaults)
        #expect(MenuBarContent.load(defaults) == .icon)
        defaults.set("bars", forKey: "menuBarContent")
        #expect(MenuBarContent.load(defaults) == .iconAndUsage)
    }
}
