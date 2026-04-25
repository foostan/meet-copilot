import SwiftUI
import AppKit
import MeetCopilotCore
import MeetCopilotCaption

struct SettingsView: View {
    @ObservedObject var settings: AppSettings

    @State private var llmKeyInput: String = ""
    @State private var llmKeySaved: Bool = false
    @State private var keychainError: String?
    @State private var meetWindows: [CapturableWindow] = []
    @State private var browserWindows: [CapturableWindow] = []
    @State private var isLoadingWindows = false
    @State private var windowError: String?
    @State private var pickerSnapshot: NSImage?
    @State private var pickerError: String?

    var body: some View {
        Form {
            captionSection
            intervalSection
            llmSection
            modelSection
            contextSection
            summaryFormatSection

            if let error = keychainError {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
            }
        }
        .padding()
        .frame(minWidth: 560, minHeight: 600)
        .task {
            await reloadWindows()
        }
    }

    // MARK: - Sections

    private var captionSection: some View {
        Section("Meet ウィンドウ") {
            HStack {
                Picker("対象ウィンドウ", selection: Binding(
                    get: { settings.captionWindowID },
                    set: { settings.captionWindowID = $0 }
                )) {
                    Text("（未選択）").tag(UInt32(0))
                    ForEach(combinedWindows) { w in
                        Text(w.displayName).tag(w.id)
                    }
                }
                Button {
                    Task { await reloadWindows() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("ウィンドウ一覧を再読み込み")
                .disabled(isLoadingWindows)
            }
            if isLoadingWindows {
                ProgressView().controlSize(.small)
            }
            if let windowError {
                Label(windowError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }
            HStack {
                Text("字幕領域:")
                if settings.captionRegion == .zero {
                    Text("自動 (画面下部 30%)")
                        .foregroundStyle(.secondary)
                } else {
                    let r = settings.captionRegion
                    Text(String(format: "x:%.2f y:%.2f w:%.2f h:%.2f",
                                 r.minX, r.minY, r.width, r.height))
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("領域を指定…") { openRegionPicker() }
                    .disabled(settings.captionWindowID == 0)
                if settings.captionRegion != .zero {
                    Button("クリア", role: .destructive) {
                        settings.captionRegion = .zero
                    }
                }
            }

            if let pickerError {
                Label(pickerError, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
            }

            Text("Meet 側で字幕（CC）を ON にしてください。ウィンドウは画面に表示されている必要があります（最小化不可）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .sheet(isPresented: Binding(
            get: { pickerSnapshot != nil },
            set: { if !$0 { pickerSnapshot = nil } }
        )) {
            if let snapshot = pickerSnapshot {
                CaptionRegionPicker(
                    snapshot: snapshot,
                    initial: settings.captionRegion,
                    onCommit: { rect in
                        settings.captionRegion = rect
                        pickerSnapshot = nil
                    },
                    onCancel: {
                        pickerSnapshot = nil
                    }
                )
            }
        }
    }

    private func openRegionPicker() {
        pickerError = nil
        guard settings.captionWindowID > 0 else {
            pickerError = "対象ウィンドウを先に選んでください"
            return
        }
        Task {
            do {
                let cg = try await WindowFinder.snapshot(windowID: CGWindowID(settings.captionWindowID))
                guard let cg else {
                    await MainActor.run {
                        pickerError = "ウィンドウのスナップショットに失敗しました"
                    }
                    return
                }
                let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                await MainActor.run {
                    pickerSnapshot = img
                }
            } catch {
                await MainActor.run {
                    pickerError = "スナップショット失敗: \(error.localizedDescription) (画面収録権限を確認)"
                }
            }
        }
    }

    private var intervalSection: some View {
        Section("間隔設定") {
            HStack {
                Text("OCR 間隔")
                    .frame(width: 80, alignment: .leading)
                Slider(value: $settings.captionInterval, in: 0.25...5.0, step: 0.25)
                Text(String(format: "%.2f 秒", settings.captionInterval))
                    .frame(width: 60, alignment: .trailing)
                    .font(.caption.monospaced())
            }
            .help("Vision OCR を走らせる頻度。短いほど即応性が高く、長いほど CPU 使用率が下がります（推奨: 0.5 秒）。")
            HStack {
                Text("整形間隔")
                    .frame(width: 80, alignment: .leading)
                Slider(value: $settings.reconstructionInterval, in: 2...30, step: 1)
                Text("\(Int(settings.reconstructionInterval)) 秒")
                    .frame(width: 60, alignment: .trailing)
                    .font(.caption.monospaced())
            }
            .help("整形フェーズの LLM 呼び出し間隔。短いと細切れの文が出やすく、長いと整理されたまとまった文が出ます。")
            HStack {
                Text("要約間隔")
                    .frame(width: 80, alignment: .leading)
                Slider(value: $settings.summaryInterval, in: 15...600, step: 15)
                Text("\(Int(settings.summaryInterval)) 秒")
                    .frame(width: 60, alignment: .trailing)
                    .font(.caption.monospaced())
            }
            .help("要約の自動更新間隔。コントロールタブのボタンで任意に再実行も可能。")
        }
    }

    private var llmSection: some View {
        Section("LLM (Anthropic)") {
            TextField("Endpoint", text: $settings.llmEndpoint)
                .textFieldStyle(.roundedBorder)
                .help("Anthropic Messages API: https://api.anthropic.com/v1/messages")
            SecureField("API Key", text: $llmKeyInput)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("API キーを保存") { saveLLMKey() }
                    .disabled(llmKeyInput.isEmpty)
                if llmKeySaved || settings.hasSecret(for: .llm) {
                    Label("保存済み", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                        .font(.caption)
                }
                Spacer()
                Button("削除", role: .destructive) {
                    try? settings.setSecret(APIKey(""), for: .llm)
                    llmKeyInput = ""
                    llmKeySaved = false
                }
                .disabled(!settings.hasSecret(for: .llm))
            }
        }
    }

    private var modelSection: some View {
        Section("モデル") {
            TextField("文章再構成モデル", text: $settings.reconstructionModel)
                .help("差分から完全な文に整形する LLM")
            TextField("翻訳モデル", text: $settings.translationModel)
            TextField("要約モデル", text: $settings.summaryModel)
            TextField("提案モデル", text: $settings.suggestionModel)
        }
    }

    private var contextSection: some View {
        Section("会議コンテキスト") {
            TextField("用途・参加者・議題（プロンプトに渡される）", text: $settings.meetingContext, axis: .vertical)
                .lineLimit(3...6)
            TextField("用語集（1 行 1 語、カンマ区切り可）", text: $settings.glossary, axis: .vertical)
                .lineLimit(3...6)
        }
    }

    private var summaryFormatSection: some View {
        Section("要約フォーマット") {
            Text("以下のテキストがそのまま要約 LLM に渡され、見出しの構造として使われます。")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: $settings.summaryFormat)
                .font(.system(.callout, design: .monospaced))
                .frame(minHeight: 120)
                .border(Color(NSColor.separatorColor))
            HStack {
                Spacer()
                Button("既定値に戻す") {
                    settings.summaryFormat = AppSettings.defaultSummaryFormat
                }
                .controlSize(.small)
            }
        }
    }

    // MARK: - Helpers

    private var combinedWindows: [CapturableWindow] {
        var seen = Set<UInt32>()
        var result: [CapturableWindow] = []
        for w in meetWindows {
            if seen.insert(w.id).inserted { result.append(w) }
        }
        for w in browserWindows {
            if seen.insert(w.id).inserted { result.append(w) }
        }
        return result
    }

    private func reloadWindows() async {
        isLoadingWindows = true
        defer { isLoadingWindows = false }
        do {
            async let meet = WindowFinder.availableMeetWindows()
            async let browsers = WindowFinder.availableBrowserWindows()
            let (m, b) = try await (meet, browsers)
            meetWindows = m
            browserWindows = b
            windowError = nil
        } catch {
            windowError = "ウィンドウ一覧の取得に失敗しました: \(error.localizedDescription)"
        }
    }

    private func saveLLMKey() {
        do {
            try settings.setSecret(APIKey(llmKeyInput), for: .llm)
            llmKeySaved = true
            llmKeyInput = ""
            keychainError = nil
        } catch {
            keychainError = "Keychain への保存に失敗しました: \(error.localizedDescription)"
        }
    }
}
