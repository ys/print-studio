import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var s: AppState
    @ObservedObject private var mon = PrinterMonitor.shared

    /// The status pill only appears when there is something to report.
    private var showStatus: Bool {
        switch mon.phase {
        case .printing, .waiting, .offline: return true
        case .idle, .unknown: return false
        }
    }

    var body: some View {
        Group {
            if s.tab == .log {
                LogView()
            } else if s.tab == .print {
                ZineSwitchboard {
                    VStack(spacing: 0) {
                        if s.sessions.count > 1 { SessionStrip() }
                        HStack(spacing: 0) {
                            PreviewPane()
                                .frame(minWidth: 440)
                            Divider()
                            ControlsPane()
                                .frame(width: 380)
                        }
                    }
                }
            } else {
                StatsView()
            }
        }
        .frame(minWidth: 820, minHeight: 600)
        .background(s.palette.bg)
        .tint(s.palette.accent)
        .preferredColorScheme(.dark)
        .onReceive(Timer.publish(every: 300, on: .main, in: .common).autoconnect()) { _ in
            s.themeTick += 1
        }
        .onAppear { mon.refresh(queue: s.queue) }
        .onChange(of: mon.connectionProblem) { problem in
            if let p = problem { s.logLine(p) }
        }
        .alert("Check the printer", isPresented: Binding(
            get: { s.printWarning != nil },
            set: { if !$0 { s.printWarning = nil } })) {
            Button("Print anyway") { s.printAnyway() }
            if s.printWarningIsPaper {
                Button("Print, don't warn about paper again") { s.printAndStopPaperCheck() }
            }
            if s.printWarningIsSize {
                Button("Print, don't warn about size again") { s.printAndStopSizeCheck() }
            }
            Button("Cancel", role: .cancel) { s.printWarning = nil }
        } message: {
            Text(s.printWarning ?? "")
        }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { _ in
            mon.refresh(queue: s.queue)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { s.newPrint() } label: {
                    Label("New print", systemImage: "square.and.pencil")
                }
                .help("New print: park this one as a tab and start fresh (Cmd-N)")
                .disabled(s.currentIsBlank || s.tab != .print)
            }
            ToolbarItem(placement: .navigation) {
                Menu {
                    Picker("Theme", selection: $s.themeChoice) {
                        ForEach(ThemeChoice.allCases, id: \.self) { t in
                            Text(t.label).tag(t)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: s.palette.safelight ? "moon.fill" : "sun.max")
                }
                .help("Theme")
                .accessibilityLabel("Theme")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { s.toggleLog() } label: {
                    Label("Log", systemImage: "list.bullet.rectangle")
                }
                .help(s.tab == .log ? "Hide the log (Cmd-L)" : "Show the log (Cmd-L)")
            }
            ToolbarItem(placement: .primaryAction) {
                if showStatus { StatusPill() }
            }
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $s.tab) {
                    Text("Print").tag(AppTab.print)
                    Text("Printer").tag(AppTab.printer)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("View")
                .frame(width: 180)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            ZineState.shared.active ? ZineState.shared.handleDrop(providers) : s.handleDrop(providers)
        }
    }
}

// MARK: - Open prints

struct SessionStrip: View {
    @EnvironmentObject var s: AppState

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(s.sessions) { x in
                    let active = x.id == s.activeID
                    HStack(spacing: 0) {
                        Button { s.switchTo(x.id) } label: {
                            HStack(spacing: 6) {
                                if let t = s.sessionThumb(x) {
                                    Image(nsImage: t).resizable().scaledToFill()
                                        .frame(width: 22, height: 22)
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                }
                                Text(s.sessionTitle(x)).lineLimit(1).font(.callout)
                            }
                            .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Switch to this print")
                        Button { s.closeSession(x.id) } label: {
                            Image(systemName: "xmark").font(.caption2)
                                .padding(.leading, 2).padding(.trailing, 10).padding(.vertical, 5)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Close this print")
                        .accessibilityLabel("Close \(s.sessionTitle(x))")
                    }
                    .background(RoundedRectangle(cornerRadius: 6)
                        .fill(active ? s.palette.tile : Color.clear))
                    .overlay(RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(active ? s.palette.accent : s.palette.line, lineWidth: 1))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(s.palette.panel)
        .overlay(alignment: .bottom) { Divider() }
    }
}
