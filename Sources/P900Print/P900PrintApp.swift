import SwiftUI
import AppKit

@main
struct P900PrintApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var state = AppState.shared

    init() {
        // Command line self test, used by check_color_pipeline.py. Never opens a window.
        if CommandLine.arguments.contains("--selftest") {
            exit(SelfTest.run(args: CommandLine.arguments))
        }
    }

    var body: some Scene {
        Window(AppConfig.appName, id: "main") {
            ContentView()
                .environmentObject(state)
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About \(AppConfig.appName)") { Support.showAbout() }
            }
            CommandGroup(replacing: .help) {
                Button("Support Print Studio…") { NSWorkspace.shared.open(Support.shopURL) }
            }
            CommandGroup(replacing: .newItem) {
                Button("New Print") { state.newPrint() }
                    .keyboardShortcut("n", modifiers: .command)
                Button(AppConfig.zine ? "Open…" : "Open Image…") {
                    ZineState.shared.active ? ZineState.shared.openPanel() : state.openPanel()
                }
                    .keyboardShortcut("o", modifiers: .command)
                Divider()
                Button("Install Photoshop Script…") { PhotoshopScript.install() }
                Button("Load Test Chart") { state.loadTestChart() }
            }
            CommandGroup(after: .toolbar) {
                Button(state.tab == .log ? "Hide Log" : "Show Log") { state.toggleLog() }
                    .keyboardShortcut("l", modifiers: .command)
                Divider()
                Toggle("Show Date Photo Taken", isOn: Binding(get: { state.showDateTaken },
                                                              set: { state.showDateTaken = $0 }))
                Toggle("Warn When Printer Paper Setting Differs", isOn: Binding(get: { state.checkPaperSize },
                                                                         set: { state.checkPaperSize = $0 }))
                Toggle("Warn About Low Resolution or Heavy Crops", isOn: Binding(get: { state.checkPrintSize },
                                                                          set: { state.checkPrintSize = $0 }))
            }
            CommandGroup(replacing: .printItem) {
                Button("Print") { if !ZineState.shared.active { state.startPrint(dryRun: false) } }
                    .keyboardShortcut("p", modifiers: .command)
            }
        }
        Settings {
            SettingsView()
                .environmentObject(state)
        }
        Window("All Prints", id: "all-prints") {
            AllPrintsView()
                .environmentObject(state)
        }
        .defaultSize(width: 780, height: 720)
    }
}

/// Print Studio is free. A quiet pointer to the shop, only in the About box and the Help menu.
enum Support {
    static let shopURL = URL(string: "https://shop.noahkalina.com")!

    static func showAbout() {
        let text = NSMutableAttributedString(
            string: "Print Studio is free. If you enjoy it, consider collecting a print from ",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor])
        text.append(NSAttributedString(string: "shop.noahkalina.com",
                                       attributes: [.font: NSFont.systemFont(ofSize: 11), .link: shopURL]))
        text.append(NSAttributedString(string: ".",
                                       attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor]))
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        text.addAttribute(.paragraphStyle, value: center, range: NSRange(location: 0, length: text.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: text])
        NSApp.activate(ignoringOtherApps: true)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
        AppState.shared.startInbox()
        PrintStats.shared.refreshInk(queue: AppState.shared.queue)
        for arg in CommandLine.arguments.dropFirst() where FileManager.default.fileExists(atPath: arg) {
            AppState.shared.load(url: URL(fileURLWithPath: arg))
            break
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let u = urls.first else { return }
        if ZineState.shared.active { ZineState.shared.load(url: u) } else { AppState.shared.load(url: u) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
