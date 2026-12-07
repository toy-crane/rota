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
        ("panel-update-baton", AnyView(PanelView(state: panel(usage), update: "0.2.0", batonRunning: true))),
        ("panel-empty", AnyView(PanelView(state: PanelState.make(accounts: [], current: nil, usage: [:], phase: .idle, now: now)))),
    ]
    // rota-keeper: the approved "첫 화면", "펼쳤을 때" and "문제가 생겼을 때", plus a failed automatic switch.
    let today1430 = Calendar.current.date(bySettingHour: 14, minute: 30, second: 0, of: now)!
    let today1420 = Calendar.current.date(bySettingHour: 14, minute: 20, second: 0, of: now)!
    // Folders the person added; nothing is listed by default.
    let projects = URL(fileURLWithPath: "/Users/me/projects")
    func rcFolder(_ name: String, on: Bool = true) -> RCFolder { RCFolder(path: projects.appendingPathComponent(name).path, addedAt: 0, isOn: on) }
    let arrowlyOff = RCServerView(folder: rcFolder("arrowly", on: false), state: .off)
    let names = displayNames(three)
    var calm = KeeperState()
    calm.autoSwitch = true
    // An hour old: "마지막 13:20 · toycrane3 → toycrane1".
    calm.lastSwitch = AutoSwitchEvent(at: today1420.addingTimeInterval(-3600), from: id(3), to: id(1), reason: .session)
    let nexusRunning = [RCServerView(folder: rcFolder("nexus"), state: .running, account: id(1)), arrowlyOff]
    func keeper(_ state: KeeperState, next: String?, servers: [RCServerView], decision: AutoSwitchDecision = .belowLimit) -> KeeperPanel {
        KeeperPanel.make(state: state, decision: decision, next: next, servers: servers, names: names, now: today1430)
    }
    let calmKeeper = keeper(calm, next: id(2), servers: nexusRunning)
    let calmPanel = PanelState.make(accounts: three, current: current, usage: usage, phase: .idle, now: now, next: calmKeeper.next)
    let expandedPanel = PanelState.make(accounts: three, current: current, usage: expandedUsage, phase: .idle, now: now, next: calmKeeper.next)

    var justSwitched = KeeperState()
    justSwitched.autoSwitch = true
    justSwitched.lastSwitch = AutoSwitchEvent(at: today1420, from: id(1), to: id(2), reason: .session, carried: 2)
    var afterUsage = usage
    afterUsage[id(1)] = UsageEntry(usage: Usage(session: bucket(100, 40 * 60), week: bucket(54, thursday)))
    afterUsage[id(2)] = UsageEntry(usage: Usage(session: bucket(8, 4 * 3600 + 40 * 60), week: bucket(34, thursday)))
    afterUsage[id(3)] = UsageEntry(usage: Usage(session: bucket(62, 3 * 3600), week: bucket(70, thursday)))
    let problemKeeper = keeper(justSwitched, next: id(3), servers: [
        RCServerView(folder: rcFolder("nexus"), state: .running, account: id(2)),
        RCServerView(folder: rcFolder("dearly"), state: .needsTrust), arrowlyOff])
    let problemPanel = PanelState.make(accounts: three, current: Identity(account: id(2), org: org), usage: afterUsage, phase: .idle,
                                       now: now, next: problemKeeper.next)

    var failed = calm
    failed.lastFailure = AutoSwitchFailure(at: today1420, from: id(1), to: id(2), reason: .session,
                                           message: "Claude가 계정을 확인하지 않았습니다. 로그인 화면이 보이면 저장된 로그인이 만료된 것입니다.", putBack: true)
    failed.pausedUntil = today1420.addingTimeInterval(1800)
    var limited = usage
    limited[id(1)] = UsageEntry(usage: Usage(session: bucket(100, 30 * 60), week: bucket(18, thursday)))
    let failedKeeper = keeper(failed, next: id(2), servers: nexusRunning)
    let emptyKeeper = keeper(calm, next: id(2), servers: [])
    let failedPanel = PanelState.make(accounts: three, current: current, usage: limited, phase: .idle, now: now, next: failedKeeper.next)

    let keeperPanels: [(String, AnyView)] = [
        ("panel-keeper", AnyView(PanelView(state: calmPanel, keeper: calmKeeper))),
        ("panel-keeper-expanded", AnyView(PanelView(state: expandedPanel, keeper: calmKeeper, expanded: true))),
        ("panel-keeper-problem", AnyView(PanelView(state: problemPanel, keeper: problemKeeper))),
        ("panel-keeper-failed", AnyView(PanelView(state: failedPanel, keeper: failedKeeper))),
        ("panel-keeper-rc-empty", AnyView(PanelView(state: calmPanel, keeper: emptyKeeper))),
    ]
    for (name, view) in panels + keeperPanels {
        // The system draws the panel on its own material; a plain window background stands in for it here.
        write(view.background(Color(nsColor: .windowBackgroundColor)), name: name, folder: folder)
    }

    let rows = SettingsAccountRow.make(accounts: five, current: current, cliSaved: Set(five.map(\.accountId)).subtracting([id(4)]))
    let waiting = CLISignInStatus(accountId: id(4), accountName: "ODD · toycrane4", email: "toycrane4@example.com",
                                  stage: .waiting(url: URL(string: "https://claude.com/cai/oauth/authorize?code=true&login_hint=toycrane4%40example.com")!))
    let settings: [(String, SettingsTab, SettingsState)] = [
        ("settings-accounts", .accounts, SettingsState(rows: rows, batonAccounts: 5, version: "0.1.0", canCheckForUpdates: true)),
        ("settings-accounts-cli-sign-in", .accounts, SettingsState(rows: rows, cliSignIn: waiting, batonAccounts: 5, version: "0.1.0")),
        ("settings-general", .general, SettingsState(rows: rows, version: "0.1.0", canCheckForUpdates: true)),
        ("settings-remote-control", .remoteControl, SettingsState(rows: rows, version: "0.1.0", keeper: problemKeeper, nextName: "ODD · toycrane3")),
        ("settings-remote-control-empty", .remoteControl, SettingsState(rows: rows, version: "0.1.0", keeper: emptyKeeper, nextName: "ODD · toycrane2")),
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

