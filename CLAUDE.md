# CLAUDE.md

このファイルは Claude Code 用のリポジトリ固有メモ。READMEに書く一般情報は `README.md` を参照。
ここには「コードを変更するときに踏み外しやすい不変条件」と「設計判断の理由」だけを残す。

## 確定済みの設計制約（勝手に変えない）

| 制約 | 理由 |
|---|---|
| macOS 13+ のみ | ScreenCaptureKit と Vision の安定挙動が前提 |
| LLM/ASR は OpenAI または Anthropic のみ | ユーザー環境のセキュリティ要件 |
| LiteLLM などの OpenAI 互換 proxy 経由を許容 | endpoint + bearer token で抽象化 |
| Chrome 拡張・`--remote-debugging-port` NG | 同セキュリティポリシー |
| 音声/字幕の保存はデフォルト OFF | 機微データ最小化 |
| API キーは必ず Keychain (`WhenUnlockedThisDeviceOnly`) | iCloud 同期させない |
| 全 untrusted text は `SafePrompt.wrap` で XML タグ隔離必須 | プロンプトインジェクション対策 |
| ScreenCaptureKit は `SCContentFilter(desktopIndependentWindow:)` | 全画面取らない（最小キャプチャ） |
| マイク権限は付与しない | 音声キャプチャを行わない設計（Whisper 系は撤去済み） |

## アーキテクチャ要約

ASR は **画面 OCR で Meet 字幕を読む方式のみ**。Whisper / マイク / システム音声キャプチャの実装は撤去済み。
詳細フローと設定一覧は `README.md` を参照。

```
Meet ウィンドウ
  → ScreenCaptureKit (低 fps、対象ウィンドウのみ)
    → Vision VNRecognizeTextRequest (.accurate)
      → CaptionExtractor → CaptionDeduplicator → CaptionDelta
        → MeetingSession
          ├ SentenceReconstructor → 整形＋翻訳（1ショット JSON）
          ├ RollingSummary
          └ ResponseSuggestions
```

LLM 呼び出しはすべて `MeetCopilotLLM/PromptTemplates.swift` 経由で、`SafePrompt.wrap` を必ず通る。

## セキュリティ観点で必ず守ること

- API キーを `print` / `os_log` の `public` 補間に流さない。`AppLogger` を経由する。
- `SafePrompt.wrap` を通さずに transcript / glossary / meetingContext / summaryFormat を LLM に渡さない。
- `EndpointValidation.validate` を通さずに任意 URL に POST しない。
- 音声・字幕データを永続化するコードを足すときは**明示的にユーザー同意 UI**を入れる。
- ScreenCaptureKit の対象は**特定ウィンドウに絞る**。`SCContentFilter(display:)` で全画面取らない。
- Keychain アクセス属性は `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` を維持。

## コーディングスタイル（このリポジトリの規約）

ユーザー指示由来:

- コメントは「なぜそうなっているか」が**非自明な場合のみ**書く。「何をしているか」コメントは書かない。
- タスク参照コメント（`// added for X`、`// fixes Y`）は書かない。
- 過剰な抽象化・将来用の機能を入れない。3 行重複は早すぎる抽象化よりマシ。
- エラーハンドリングは framework が保証しているものは信用、境界（user input / external API）でだけ検証する。
- Swift 5 言語モード前提。Swift 6 strict concurrency への移行はまだしない（`@unchecked Sendable` が増える見込み）。
- 絵文字を勝手に追加しない。

## デバッグのヒント

- ログは `Console.app` で `subsystem = app.meetcopilot` で絞る。
- カテゴリ: `llm`, `llm.anthropic`, `caption`, `session`, `reconstructor`。
- Caption OCR で何を拾っているかを見るには `caption` カテゴリの info ログ。
- `AppLogger` は `.private` 補間 + `Redact.scrub` の二重防御。値を見たいときは一時的に `print` を仕込み、コミット前に消す。
