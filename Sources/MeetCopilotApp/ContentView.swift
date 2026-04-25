import SwiftUI

struct ContentView: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: AppSettings
    @State private var selectedTab: Tab = .control

    enum Tab: String, CaseIterable, Identifiable {
        case control = "コントロール"
        case settings = "設定"
        var id: String { rawValue }
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            ControlView(state: state, settings: settings)
                .tabItem { Label(Tab.control.rawValue, systemImage: "waveform") }
                .tag(Tab.control)

            SettingsView(settings: settings)
                .tabItem { Label(Tab.settings.rawValue, systemImage: "gear") }
                .tag(Tab.settings)
        }
        .frame(minWidth: 900, minHeight: 700)
    }
}

private struct ControlView: View {
    @ObservedObject var state: AppState
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                statusBadge
                Spacer()
                if case .running = state.status {
                    Button(role: .destructive) {
                        Task { await state.stop() }
                    } label: {
                        Label("停止", systemImage: "stop.circle.fill")
                    }
                } else {
                    Button {
                        Task { await state.start() }
                    } label: {
                        Label("開始", systemImage: "play.circle.fill")
                    }
                    .disabled(!state.canStart)
                }
            }

            if !state.statusMessage.isEmpty {
                Text(state.statusMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            Divider()

            HStack(alignment: .top, spacing: 12) {
                DeltasColumn(deltas: state.deltas)
                    .frame(minWidth: 220, maxWidth: 320)
                SentencesColumn(sentences: state.sentences)
                    .frame(maxWidth: .infinity)
            }

            Divider()

            HStack(alignment: .top, spacing: 12) {
                SummaryColumn(
                    text: state.summary,
                    isRunning: state.status == .running,
                    onRefresh: { Task { await state.requestSummary() } }
                )
                SuggestionsColumn(suggestions: state.suggestions)
            }
        }
        .padding()
    }

    private var statusBadge: some View {
        let color: Color = {
            switch state.status {
            case .idle: return .secondary
            case .starting, .stopping: return .orange
            case .running: return .red
            case .failed: return .pink
            }
        }()
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(label(for: state.status)).font(.headline)
        }
    }

    private func label(for status: SessionStatus) -> String {
        switch status {
        case .idle: return "待機中"
        case .starting: return "開始中"
        case .running: return "録音中"
        case .stopping: return "停止中"
        case .failed(let m): return "エラー: \(m)"
        }
    }
}

private struct DeltasColumn: View {
    let deltas: [DeltaLine]

    var body: some View {
        VStack(alignment: .leading) {
            Text("キャプチャ").font(.headline)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(deltas.suffix(120)) { d in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(d.capturedAt, format: .dateTime.hour().minute().second())
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                                Text(d.text)
                                    .font(.callout)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 1)
                            .id(d.id)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: deltas.last?.id) { id in
                    guard let id = id else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
            .background(Color(NSColor.textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct SentencesColumn: View {
    let sentences: [SentenceLine]

    var body: some View {
        VStack(alignment: .leading) {
            Text("字幕 / 翻訳").font(.headline)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(sentences) { s in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.englishText)
                                    .font(.body)
                                    .textSelection(.enabled)
                                if !s.japaneseText.isEmpty {
                                    Text(s.japaneseText)
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.accentColor.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .id(s.id)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: sentences.last?.id) { id in
                    guard let id = id else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .bottom) }
                }
            }
            .background(Color(NSColor.textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct SummaryColumn: View {
    let text: String
    let isRunning: Bool
    let onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("要約").font(.headline)
                Spacer()
                Button {
                    onRefresh()
                } label: {
                    Label("更新", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(!isRunning)
                .help("要約を即時に再生成します（返答候補もこのタイミングで更新されます）")
            }
            ScrollView {
                Text(text.isEmpty ? "—" : text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .textSelection(.enabled)
            }
            .background(Color(NSColor.textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct SuggestionsColumn: View {
    let suggestions: [ResponseSuggestion]

    var body: some View {
        VStack(alignment: .leading) {
            Text("返答候補").font(.headline)
            ScrollView {
                if suggestions.isEmpty {
                    Text("—").padding(8).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(suggestions) { s in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.en).font(.body)
                                Text(s.ja).font(.callout).foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.accentColor.opacity(0.08))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .onTapGesture {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(s.en, forType: .string)
                            }
                            .help("クリックで英文をクリップボードにコピー")
                        }
                    }
                    .padding(6)
                }
            }
            .background(Color(NSColor.textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }
}
