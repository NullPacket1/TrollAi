# TroLAí

**Your models. Your keys. Your AI.**

Current source version: **2.4.9+25**.

TroLAí is an Android-first, bring-your-own-key (BYOK) AI client built with Flutter. It connects directly from the phone to OpenAI, Anthropic Claude, OpenRouter, and custom OpenAI-compatible endpoints. AI provider requests go directly from the phone to the configured provider. TroLAí does not require an app account, subscription, license server, or hosted API-key relay.

## What is included

### Chat and conversation management

- Streaming chat with stop/cancel and bounded request/stream timeouts.
- Local SQLite conversation storage.
- Conversation search across titles, providers, model IDs, message text, attachment names, and extracted text.
- Rename, delete, edit-and-resend, regenerate, copy, read-aloud, and Markdown export for conversations.
- Markdown rendering and selectable code/text responses.
- Two-model comparison using the same text prompt.
- Free 2-Stage Research workflow: two provider calls create an investigation plan and then a structured report. It uses model knowledge and supplied chat/files; it does not perform live web search or generate verified external citations.
- Live Model Switch: change provider/model in an existing conversation without creating a new chat. Earlier messages remain in the conversation; only subsequent requests use the newly selected model.
- Custom Model Profiles: save and apply provider, model ID, system prompt, temperature, and output-token settings. Up to 100 profiles are stored locally and included in JSON backups.
- Prompt Compiler: turn a rough request into a structured reusable prompt, then copy it or place it back into the composer.

### Providers and models

- OpenAI Chat Completions, Anthropic Messages, OpenRouter Chat Completions, and custom OpenAI-compatible endpoints.
- Multiple named profiles and API keys per provider, including multiple custom endpoints.
- Secure per-profile credential storage through `flutter_secure_storage`.
- HTTPS-only API roots, no automatic redirects, and re-entry of the key whenever an endpoint changes.
- Provider connection checks and live model discovery; Anthropic model pagination is supported.
- Manual model IDs for compatible endpoints with incomplete model catalogs.
- Favourite models with an All/Favorites filter and per-model manual pricing.
- OpenRouter model pricing is imported automatically when the model catalog exposes prompt/completion rates. Other rates can be entered manually in USD per million tokens.

### Attachments and voice

- Image attachments: PNG, JPEG, WebP, and GIF (up to 8 MB each).
- UTF-8 text/code attachments: TXT, Markdown, CSV, JSON, XML, LOG, YAML, HTML, CSS, JavaScript, Dart, Python, Java, Kotlin, shell, and SQL (up to 2 MB each).
- Local text extraction for selectable-text PDF, DOCX, XLSX, XLSM, and PPTX; Office XML parsing matches namespace-prefixed elements. DOCX/XLSX/PPTX are parsed from their Office Open XML packages; PDFium is initialized before the app UI and bundled through native assets at build time. PDF extraction does not perform OCR.
- Audio-file transcription for MP3, MP4, M4A, WAV, WebM, MPEG, and MPGA through a direct OpenAI profile and the `gpt-4o-mini-transcribe` model. Transcription is sent to OpenAI and is separately billed; transcription usage is not included in TroLAí's chat token/cost meter.
- Up to 10 attachments and 15 MB total extracted attachment content per message. Individual limits also apply: 8 MB per image, 2 MB per text file, 10 MB per document, and 25 MB per audio file.
- Image payloads use the selected provider's image content format; text, documents, and audio transcripts are added to the prompt as extracted text.
- Android speech-to-text dictation and text-to-speech read-aloud.

Vision support depends on the selected model and provider. Video frames are not analyzed; MP4/WebM files are only passed through the audio transcription path.

### Local tools, usage, and backups

- Optional function calling for three local, side-effect-free tools: device time, word count, and basic arithmetic. No shell, arbitrary code execution, filesystem access, or network tool is exposed.
- Input/output token usage is recorded when the provider reports it; otherwise TroLAí estimates tokens from text length.
- Cost tracking uses model rates. Unknown rates remain $0 until configured and should not be interpreted as free usage.
- Full JSON backup and restore, with merge or replace options.
- Usage CSV export for external spreadsheets and bookkeeping. Backups include conversations, supported attachments, provider metadata, model catalogs, preferences, pricing, and usage. **API keys are never exported.** Imported provider profiles are disabled and require the user to verify/re-enter credentials before use.
- Dark and light themes.

## Requirements

- Flutter 3.50.4 with Dart SDK 3.14 or newer (the CI pins Flutter 3.50.4 for repeatable builds; required by the document extraction dependency).
- Flutter 3.50.4-generated Android toolchain (AGP 9.3.1 / Gradle 9.5.0 template) and Java 17; CI checks minimum supported versions before compiling.
- A developer API key from each provider you intend to use. Consumer subscriptions for ChatGPT or Claude are not API keys; API usage is billed separately by the relevant provider.

## Build APK and AAB with GitHub Actions

1. Extract the ZIP archive.
2. Upload the **contents** of the `trolai` folder to the root of your GitHub repository. Include hidden files and directories, especially `.github`.
3. Push to `main` or `master`, or open **Actions → Build TroLAí APK → Run workflow**.
4. Wait for Analyze, tests, APK build, and App Bundle build to finish successfully.
5. Download the `trolai-android-apk` artifact. It contains `app-release.apk`, `app-release.aab`, SHA-256 checksum files, and the resolved `pubspec.lock`. After the first successful build, copy `pubspec.lock` from the artifact into the repository root and push it so future builds use the same resolved dependency versions.
6. Install the APK for device testing. Use the AAB only for a Play-compatible publishing workflow after configuring your own signing key.

The workflow pins Flutter 3.50.4, generates the Android platform project in CI, sets Flutter's legacy-plugin compatibility flags, validates the generated AGP/Gradle/Kotlin versions, adds Internet and microphone permissions plus Speech Recognition and Text-to-Speech package-visibility queries, configures the app label and the exact user-provided launcher artwork, runs `dart format`, `flutter analyze`, and `flutter test`, then builds both APK and AAB. The first successful workflow also includes the resolved `pubspec.lock` in its artifact; add that file to the repository and commit it to make later dependency resolution repeatable. GitHub Actions is the required final compile/test gate because the source-authoring environment may not have Flutter installed.

## Optional private release signing

For a personal upload key and Play Store publishing, follow [RELEASE_SIGNING.md](RELEASE_SIGNING.md). The workflow reads four GitHub Actions secrets and never stores the keystore in the repository. Without those secrets, the build uses Flutter's default debug signing configuration: suitable only for local testing, not Play Store publication or stable updates.

## Connect a provider

1. Open **Providers** and choose OpenAI, Anthropic, OpenRouter, or Custom API.
2. Add a profile name, HTTPS API base URL, and API key. Multiple profiles may be created for the same provider.
3. Use **Save + test models**, or save the profile and test it later. Enable the profile.
4. Open **Models** and select the profile. Refresh its live model catalog or add an exact model ID manually.
5. Select a model, configure pricing if needed, and start chatting.

Default API roots:

| Provider | API base URL |
|---|---|
| OpenAI | `https://api.openai.com/v1` |
| Anthropic | `https://api.anthropic.com/v1` |
| OpenRouter | `https://openrouter.ai/api/v1` |
| Custom API | Your provider's HTTPS OpenAI-compatible `/v1` base URL |

Custom providers must implement the OpenAI-compatible `/models` and `/chat/completions` endpoints. This release's OpenAI integration uses Chat Completions; the Responses API is not implemented. Some model IDs returned by provider catalogs may support embeddings, moderation, or other tasks rather than chat; choose a chat-capable model.

## Security and privacy

- API keys are stored on-device in Android secure storage backed by Android Keystore facilities.
- Conversation history is kept in the app-private SQLite database; this release does not encrypt that database or exported JSON backups with a password.
- There is no TroLAí application server. Prompts, images, text attachments, and keys are sent directly to the configured provider endpoint.
- Provider endpoints must use HTTPS. Automatic redirects are disabled on authenticated requests.
- Changing a profile's endpoint requires re-entering its API key, including when only the URL path changes.
- Android backup is disabled by the build workflow.
- API keys are excluded from JSON backup and Markdown conversation export.
- A rooted or compromised device may expose app data. Secure storage reduces risk but cannot make a compromised device safe.
- A custom endpoint receives the content sent to it. Only use endpoints you trust.
- Configure provider-side spending limits. TroLAí's usage/cost panel is informational, not the provider's billing ledger.

## Quality gate and known limitations

- A ZIP inspection or source review is not proof of a successful Android compile. Treat a revision as build-verified only after all GitHub Actions steps pass and the APK installs and runs on a physical/emulated device.
- Speech recognition availability and language depend on the Android device's installed speech service and microphone permission.
- Comparison currently accepts text prompts only.
- Scanned/image-only PDFs are not OCR-processed. PDF extraction works on selectable text and supported PDF structures. Office document extraction handles textual document content, not embedded images, charts, macros, or full formatting.
- Audio transcription requires a direct OpenAI API profile and incurs separate provider charges; those charges are not included in chat usage totals.
- Attachments are extracted locally where supported, then the extracted text/image data is sent to the selected AI provider as part of the chat request.
- Token estimates are approximate. Per-model pricing can change, and manually entered rates can become stale. Provider dashboards remain authoritative for charges.
- No cloud sync, user accounts, hosted proxy, or API-key relay is included.

## Project layout

```text
lib/
  core/       Theme and shared infrastructure
  models/     Provider, model, model-profile, usage, attachment, and chat data models
  screens/    Chat, model manager, provider manager, settings
  services/   Provider API, AI workflow prompts, SQLite storage, document extraction, and voice services
  state/      Application state, migration, backup, usage tracking
  main.dart
assets/branding/       TroLAí app artwork
android-res/           Android launcher icons copied during CI
.github/workflows/     Android Analyze/Test/APK/AAB workflow

test/                  Model, model-profile, workflow-prompt, security, streaming, transcription, document, attachment, tool, usage tests
```

## License

MIT. See [LICENSE](LICENSE).
