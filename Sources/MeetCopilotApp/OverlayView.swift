import SwiftUI

/// Compact overlay shown while a meeting is running.
struct OverlayView: View {
    @ObservedObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Divider().opacity(0.3)
            sentencesArea
            Divider().opacity(0.3)
            suggestionsArea
        }
        .padding(10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(.white.opacity(0.1), lineWidth: 1)
        )
        .frame(minWidth: 360, minHeight: 280)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(state.status == .running ? .red : .gray)
                .frame(width: 8, height: 8)
            Text("MeetCopilot")
                .font(.caption.bold())
            Spacer()
            if state.status == .running {
                Button("停止") {
                    Task { await state.stop() }
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        }
    }

    private var sentencesArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(state.sentences.suffix(40)) { s in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.englishText)
                                .font(.caption)
                                .textSelection(.enabled)
                            if !s.japaneseText.isEmpty {
                                Text(s.japaneseText)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                        .id(s.id)
                    }
                }
            }
            .frame(maxHeight: 180)
            .onChange(of: state.sentences.last?.id) { id in
                guard let id = id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .bottom) }
            }
        }
    }

    private var suggestionsArea: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("返答候補")
                .font(.caption2.bold())
                .foregroundStyle(.secondary)
            if state.suggestions.isEmpty {
                Text("—")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.suggestions) { s in
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(s.en, forType: .string)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.en).font(.caption)
                            Text(s.ja).font(.caption2).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(6)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help("クリックで英文をコピー")
                }
            }
        }
    }
}
