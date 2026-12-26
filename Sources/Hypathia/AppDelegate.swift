import AppKit
import HypathiaCore
import WebKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, WKScriptMessageHandler {
    private var window: NSWindow!
    private var web: WKWebView!
    private var light: NSStatusItem?
    private let session = MeetingSession()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.menu()
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "app")
        web = WKWebView(frame: .zero, configuration: config)

        // No minimise button: while it listens, the window with its red light stays in sight.
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 760),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Hypathia"
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.minSize = NSSize(width: 340, height: 420)
        window.contentView = web
        if !window.setFrameUsingName("main") { window.center() }
        window.setFrameAutosaveName("main")

        session.onChange = { [weak self] in self?.push() }
        if let page = Bundle.main.url(forResource: "index", withExtension: "html") {
            web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let cmd = m["cmd"] as? String else { return }
        switch cmd {
        case "ready": push(); session.listWindows()
        case "windows": session.listWindows()
        case "start": session.start(mic: m["mic"] as? Bool ?? false, window: UInt32(clamping: m["window"] as? Int ?? 0))
        case "stop": session.stop(because: "")
        case "notes": session.notes = m["notes"] as? String ?? ""
        case "route": session.setRoute(bedrock: m["bedrock"] as? Bool ?? false, region: m["region"] as? String ?? "")
        case "keys":
            session.saveKeys(claude: m["claude"] as? String ?? "", eleven: m["eleven"] as? String ?? "")
        case "help":
            if let kind = ClaudeAPI.Help(rawValue: m["kind"] as? String ?? "") {
                session.help(kind, rough: String((m["rough"] as? String ?? "").prefix(1000)))
            }
        case "permission":
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
        default: break
        }
    }

    private func push() {
        guard let data = try? JSONEncoder().encode(session.view) else { return }
        web.evaluateJavaScript("show(\(String(decoding: data, as: UTF8.self)))", completionHandler: nil)
        if session.view.phase == .idle {
            if let light { NSStatusBar.system.removeStatusItem(light) }
            light = nil
        } else if light == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.attributedTitle = NSAttributedString(string: "● Listening", attributes: [.foregroundColor: NSColor.systemRed])
            light = item
        }
    }

    /// Without an Edit menu, paste does not work in the window.
    private static func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let holder = NSMenuItem(), menu = NSMenu(title: title)
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            holder.submenu = menu
            bar.addItem(holder)
        }
        add("Hypathia", [("Quit Hypathia", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"),
                     ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                     ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        add("Window", [("Close", #selector(NSWindow.performClose(_:)), "w")])
        return bar
    }
}
