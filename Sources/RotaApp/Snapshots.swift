import AppKit
import RotaCore
import SwiftUI

/// Draws the real panel, settings window and menu bar item with sample accounts, light and dark, without
/// touching any live data: the samples mirror the approved screens ("첫 화면", "펼쳤을 때", "설정 창").
@MainActor
func renderSnapshots(to folder: URL) {
    _ = NSApplication.shared
    let now = Date()
    let org = "0000000f-0000-4000-8000-00000000000f"
    func id(_ n: Int) -> String { String(format: "%08x-0000-4000-8000-%012x", n, n) }
    func account(_ n: Int, _ local: String, signedIn: Bool = true) -> SavedAccount {
        SavedAccount(accountId: id(n), orgId: org, email: "\(local)@example.com", orgName: "ODD", savedAt: Double(n), addedAt: Double(n),
                     signIn: SignIn(config: signedIn ? ["oauth:tokenCacheV2": "x"] : [:], cookieSchema: 24,
                                    cookies: signedIn ? [["name": .text("sessionKey")]] : []))
    }
    let three = [account(1, "toycrane1"), account(2, "toycrane2"), account(3, "toycrane3")]
    // docs/specs/login-expiry/prototype.html: one sign-in runs out in 3 days, one ran out yesterday.
    func expiring(_ account: SavedAccount, in seconds: TimeInterval) -> SavedAccount {
        var account = account
        account.savedAt = (now.timeIntervalSince1970 - 23 * 86_400) * 1000
        let micro = Int64((now.timeIntervalSince1970 + seconds + 11_644_473_600) * 1_000_000)
        account.signIn.cookies = [["name": .text("sessionKey"), "expires_utc": .integer(String(micro))]]
        return account
    }
    let expiry = [expiring(account(9, "toycrane"), in: 3 * 86_400 + 3600), account(1, "toycrane1"), account(2, "toycrane2"),
                  expiring(account(4, "toycrane4"), in: -86_400)]
    let five = [account(9, "toycrane")] + three + [account(4, "toycrane4")]
    func bucket(_ used: Double, _ after: TimeInterval?) -> Usage.Bucket { .init(used: used, resetsAt: after.map(now.addingTimeInterval)) }
    // Thursday 21:00 for the weekly resets, so the text reads like the prototype's "목 21:00".
    let thursday = Calendar.current.nextDate(after: now.addingTimeInterval(86_400), matching: DateComponents(hour: 21, minute: 0, weekday: 5),
                                             matchingPolicy: .nextTime)!.timeIntervalSince(now)
    var usage: [String: UsageEntry] = [
        id(1): UsageEntry(usage: Usage(session: bucket(42, 72 * 60), week: bucket(18, thursday))),
        id(2): UsageEntry(usage: Usage(session: bucket(8, 4 * 3600), week: bucket(34, thursday))),
        id(3): UsageEntry(usage: Usage(session: bucket(100, 40 * 60), week: bucket(97, thursday))),
    ]
    let current = Identity(account: id(1), org: org)
    func panel(_ usage: [String: UsageEntry], accounts: [SavedAccount] = three, phase: Phase = .idle, cli: CLIState? = nil) -> PanelState {
        PanelState.make(accounts: accounts, current: current, usage: usage, phase: phase, now: now, cli: cli)
    }

    // docs/specs/sign-in-needed/prototype.html: toycrane's CLI sign-in ended two days ago, toycrane1's Desktop one runs
    // out in 3 days, the current toycrane2's CLI one in 5, toycrane3 has none, and toycrane4's both ended.
    // Noon `days` from today, so the days left read the same at any hour.
    func noon(_ days: Int) -> Date { Calendar.current.startOfDay(for: now).addingTimeInterval(Double(days) * 86_400 + 12 * 3600) }
    let needed = [account(9, "toycrane"), expiring(account(1, "toycrane1"), in: noon(3).timeIntervalSince(now)), account(2, "toycrane2"),
                  account(3, "toycrane3"), expiring(account(4, "toycrane4"), in: noon(-16).timeIntervalSince(now))]
    let neededCLI = CLISignIns(saved: [id(9), id(1), id(2), id(4)],
                               expiries: [id(9): noon(-2), id(2): noon(5), id(4): noon(-4)])
    let neededCurrent = Identity(account: id(2), org: org)
    let neededUsage: [String: UsageEntry] = [
        id(9): UsageEntry(usage: Usage(session: bucket(0, nil), week: bucket(22, thursday))),
        id(1): UsageEntry(usage: Usage(session: bucket(100, 40 * 60), week: bucket(20, thursday))),
        id(2): UsageEntry(usage: Usage(session: bucket(12, 3 * 3600 + 240), week: bucket(41, thursday))),
        id(3): UsageEntry(usage: Usage(session: bucket(5, nil), week: bucket(18, thursday))),
    ]
    func neededPanel(busy: String? = nil, cli: CLISignIns = neededCLI) -> PanelState {
        PanelState.make(accounts: needed, current: neededCurrent, usage: neededUsage, phase: .idle, now: now, cliSignIns: cli, cliBusy: busy)
    }

    var expandedUsage = usage
    let resetExpiry = Calendar.current.date(byAdding: .day, value: 6, to: now)!
    expandedUsage[id(1)] = UsageEntry(usage: Usage(session: bucket(42, 72 * 60), week: bucket(18, thursday),
                                                   models: [.init(name: "Fable", bucket: bucket(24, thursday))],
                                                   limitResets: [.init(name: "Full reset", remaining: 1, expiresAt: resetExpiry)]))

    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

    let panels: [(String, AnyView)] = [
        ("panel", AnyView(PanelView(state: panel(usage)))),
        ("panel-expanded", AnyView(PanelView(state: panel(expandedUsage), expanded: true))),
        ("panel-switching", AnyView(PanelView(state: panel(usage, phase: .switching(accountId: id(2)))))),
        ("panel-cli-tag", AnyView(PanelView(state: panel(usage, cli: .account(Identity(account: id(2), org: org)))))),
        ("panel-update", AnyView(PanelView(state: panel(usage), update: "0.2.0"))),
        ("panel-login-expired", AnyView(PanelView(state: panel(usage, accounts: expiry)))),
        ("panel-sign-in-needed", AnyView(PanelView(state: neededPanel()))),
        ("panel-sign-in-needed-busy", AnyView(PanelView(state: neededPanel(busy: id(9))))),
        ("panel-sign-in-needed-none", AnyView(PanelView(state: neededPanel(cli: CLISignIns(saved: Set(needed.map(\.accountId))))))),
        ("panel-empty", AnyView(PanelView(state: PanelState.make(accounts: [], current: nil, usage: [:], phase: .idle, now: now)))),
    ]
    // rota-keeper, as docs/specs/rota-ui-cleanup/prototype.html draws it: the present only, no switch news.
    // Folders the person added; nothing is listed by default.
    let projects = URL(fileURLWithPath: "/Users/me/projects")
    func rcFolder(_ name: String, on: Bool = true) -> RCFolder { RCFolder(path: projects.appendingPathComponent(name).path, addedAt: 0, isOn: on) }
    let arrowlyOff = RCServerView(folder: rcFolder("arrowly", on: false), state: .off)
    var calm = KeeperState()
    calm.autoSwitch = true
    // A failed automatic switch changes nothing on screen: it went to a notification.
    calm.lastFailure = AutoSwitchFailure(at: now, from: id(1), to: id(2), reason: .session, message: "m", putBack: true)
    let nexusRunning = [RCServerView(folder: rcFolder("nexus"), state: .running, account: id(1)), arrowlyOff]
    let calmKeeper = KeeperPanel.make(state: calm, servers: nexusRunning)
    let calmPanel = PanelState.make(accounts: three, current: current, usage: usage, phase: .idle, now: now)
    let expandedPanel = PanelState.make(accounts: three, current: current, usage: expandedUsage, phase: .idle, now: now)
    let trustKeeper = KeeperPanel.make(state: calm, servers: [
        RCServerView(folder: rcFolder("nexus"), state: .running, account: id(1)),
        RCServerView(folder: rcFolder("dearly"), state: .needsTrust), arrowlyOff])
    let emptyKeeper = KeeperPanel.make(state: calm, servers: [])
    let manyNames = ["robo", "dotfiles", "skills", "blog", "infra", "design-system", "mobile-app", "api-gateway", "notes",
                     "experiments", "billing", "landing", "admin", "docs-site", "scratch"]
    let manyKeeper = KeeperPanel.make(state: calm, servers: [
        RCServerView(folder: rcFolder("nexus"), state: .running, account: id(1)),
        RCServerView(folder: rcFolder("dearly"), state: .needsTrust), arrowlyOff]
        + manyNames.enumerated().map { i, name in
            RCServerView(folder: rcFolder(name, on: i % 4 != 3), state: i % 4 != 3 ? .running : .off, account: id(1))
        })
    var autoOff = calm
    autoOff.autoSwitch = false
    let autoOffKeeper = KeeperPanel.make(state: autoOff, servers: nexusRunning)

    let keeperPanels: [(String, AnyView)] = [
        ("panel-keeper", AnyView(PanelView(state: calmPanel, keeper: calmKeeper))),
        ("panel-keeper-expanded", AnyView(PanelView(state: expandedPanel, keeper: calmKeeper, expanded: true))),
        ("panel-keeper-trust", AnyView(PanelView(state: calmPanel, keeper: trustKeeper))),
        ("panel-keeper-rc-empty", AnyView(PanelView(state: calmPanel, keeper: emptyKeeper))),
    ]
    for (name, view) in panels + keeperPanels {
        // The system draws the panel on its own material; a plain window background stands in for it here.
        write(view.background(Color(nsColor: .windowBackgroundColor)), name: name, folder: folder)
    }

    let rows = SettingsAccountRow.make(accounts: five, current: current, cliSaved: Set(five.map(\.accountId)).subtracting([id(4)]))
    let fourteen = five + (5..<14).map { account(10 + $0, "side-project-\($0)") }
    let expiryRows = SettingsAccountRow.make(accounts: expiry, current: current, cliSaved: Set(expiry.map(\.accountId)), now: now)
    let manyRows = SettingsAccountRow.make(accounts: fourteen, current: current, cliSaved: Set(fourteen.map(\.accountId)))
    let waiting = CLISignInStatus(accountId: id(4), accountName: "ODD · toycrane4", email: "toycrane4@example.com",
                                  stage: .waiting(url: URL(string: "https://claude.com/cai/oauth/authorize?code=true&login_hint=toycrane4%40example.com")!))
    let settings: [(String, SettingsTab, SettingsState)] = [
        ("settings-accounts", .accounts, SettingsState(rows: rows, version: "0.1.0", canCheckForUpdates: true)),
        ("settings-accounts-cli-sign-in", .accounts, SettingsState(rows: rows, cliSignIn: waiting, version: "0.1.0")),
        ("settings-general", .general, SettingsState(rows: rows, commandLineInstalled: true, version: "0.1.0", canCheckForUpdates: true)),
        ("settings-accounts-login-expiry", .accounts, SettingsState(rows: expiryRows, version: "0.1.0")),
        ("settings-accounts-sign-in-needed", .accounts, SettingsState(
            rows: SettingsAccountRow.make(accounts: needed, current: neededCurrent, cli: neededCLI, now: now), version: "0.1.0")),
        ("settings-accounts-many", .accounts, SettingsState(rows: manyRows, version: "0.1.0")),
        ("settings-accounts-empty", .accounts, SettingsState(rows: [], version: "0.1.0")),
        ("settings-general-no-cli", .general, SettingsState(rows: rows, commandLineInstalled: false, version: "0.1.0", canCheckForUpdates: true)),
        ("settings-remote-control", .remoteControl, SettingsState(rows: rows, version: "0.1.0", keeper: trustKeeper)),
        ("settings-remote-control-many", .remoteControl, SettingsState(rows: rows, version: "0.1.0", keeper: manyKeeper)),
        ("settings-remote-control-empty", .remoteControl, SettingsState(rows: rows, version: "0.1.0", keeper: emptyKeeper)),
        ("settings-remote-control-auto-off", .remoteControl, SettingsState(rows: rows, version: "0.1.0", keeper: autoOffKeeper)),
    ]
    for (name, tab, state) in settings {
        write(SettingsView(state: state, tab: .constant(tab)).background(Color(nsColor: .windowBackgroundColor)), name: name, folder: folder)
    }

    // The menu bar item on a light and a dark bar.
    usage[id(1)] = UsageEntry(usage: Usage(session: bucket(42, 72 * 60), week: bucket(18, thursday)), failure: nil)
    let items: [(String, NSImage)] = [
        ("menubar-usage", MenuBarImage.usage("42%", dimmed: false)),
        ("menubar-usage-dimmed", MenuBarImage.usage("42%", dimmed: true)),
        ("menubar-usage-limit", MenuBarImage.usage("100%", dimmed: false)),
        ("menubar-icon", MenuBarImage.resting),
        ("menubar-switching", MenuBarImage.spinner[3]),
        ("menubar-usage-dot", MenuBarImage.usage("8%", dimmed: false, dot: true)),
        ("menubar-icon-dot", MenuBarImage.restingWithDot),
    ]
    for (name, image) in items { writeMenuBar(image, name: name, folder: folder) }
    if let icon = AppIcon.image(size: 256), let tiff = icon.tiffRepresentation,
       let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
        try? png.write(to: folder.appendingPathComponent("app-icon.png"))
    }
}

/// Renders a view through AppKit, so native controls (toggles, pickers, buttons) draw as they do on screen.
@MainActor
private func write<V: View>(_ view: V, name: String, folder: URL) {
    for (theme, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: appearance)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
        host.cacheDisplay(in: host.bounds, to: rep)
        let file = folder.appendingPathComponent("\(name)-\(theme).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
        print(file.path)
    }
}

/// The template image tinted as macOS tints it on a light and a dark menu bar, at 4x.
@MainActor
private func writeMenuBar(_ image: NSImage, name: String, folder: URL) {
    for (theme, bar, ink) in [("light", NSColor(white: 0.93, alpha: 1), NSColor.black), ("dark", NSColor(white: 0.16, alpha: 1), NSColor.white)] {
        let width = image.size.width + 26
        let canvas = NSImage(size: NSSize(width: width, height: 24), flipped: false) { rect in
            bar.setFill(); rect.fill()
            let template = image.copy() as! NSImage
            template.isTemplate = false
            let tinted = NSImage(size: template.size, flipped: false) { r in
                template.draw(in: r); ink.set(); r.fill(using: .sourceAtop); return true
            }
            tinted.draw(in: NSRect(x: 13, y: (24 - image.size.height) / 2, width: image.size.width, height: image.size.height))
            return true
        }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * 4), pixelsHigh: 96, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        canvas.draw(in: NSRect(x: 0, y: 0, width: width * 4, height: 96))
        NSGraphicsContext.restoreGraphicsState()
        let file = folder.appendingPathComponent("\(name)-\(theme).png")
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
        print(file.path)
    }
}

