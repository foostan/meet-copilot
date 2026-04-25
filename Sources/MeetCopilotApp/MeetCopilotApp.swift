import SwiftUI
import AppKit

@main
struct MeetCopilotApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var state: AppState
    @State private var overlay = FloatingPanelController()

    init() {
        let s = AppSettings()
        _settings = StateObject(wrappedValue: s)
        _state = StateObject(wrappedValue: AppState(settings: s))
    }

    var body: some Scene {
        WindowGroup("MeetCopilot") {
            ContentView(state: state, settings: settings)
                .onChange(of: state.status) { newStatus in
                    switch newStatus {
                    case .running:
                        overlay.show(state: state)
                    case .idle, .failed:
                        overlay.hide()
                    default:
                        break
                    }
                }
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(after: .windowList) {
                Button("オーバーレイを表示/非表示") {
                    overlay.toggle(state: state)
                }
                .keyboardShortcut("\\", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            MenuBarContent(state: state) {
                overlay.toggle(state: state)
            }
        } label: {
            Image(systemName: state.status == .running ? "record.circle.fill" : "waveform")
                .symbolRenderingMode(.palette)
                .foregroundStyle(state.status == .running ? .red : .primary)
        }
        .menuBarExtraStyle(.menu)
    }
}

private struct MenuBarContent: View {
    @ObservedObject var state: AppState
    let toggleOverlay: () -> Void

    var body: some View {
        if state.status == .running {
            Button("停止") { Task { await state.stop() } }
        } else {
            Button("開始") { Task { await state.start() } }
                .disabled(!state.canStart)
        }
        Button("オーバーレイの表示/非表示") { toggleOverlay() }
            .keyboardShortcut("\\", modifiers: [.command, .shift])
        Divider()
        Text(state.statusMessage.isEmpty ? "待機中" : state.statusMessage)
        Divider()
        Button("終了") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
