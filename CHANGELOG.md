# Changelog

## 2.4.9+25
- Turning Voice off now stops both active speech recognition and text-to-speech; the chat screen also handles the race where the setting changes while Android speech recognition is initializing.
- Voice cleanup is awaited safely without blocking widget disposal.
- Rename the two-step model-only research tool to `2-Stage Research` throughout user-facing documentation so it does not imply live web search or external source verification.
- Rename the provider action to `Save + test` and report explicitly when a profile was saved but its connection test failed.
- Re-audit all interactive screens, callback wiring, provider/API flows, Android resources, tests inventory, and CI scripts. Static checks pass; Dart/Flutter tests and a real Android build still require CI/device execution.

## 2.4.8+24
- Removed the last obsolete license-related GitHub Actions environment variables and build branches.
- Model profiles are removed when their provider profile is deleted or its endpoint identity changes, preventing stale presets from being applied to a different service.
- Chat and workflow usage now keeps accounting for partial responses received before a user stops a stream; interrupted Deep Research reports preserve the partial text.
- Bumped the Android version to 2.4.8+24.


## 2.4.7+23

- Removed the Pro lock, license activation, license server and Owner sales integration from the Android app. All four advanced chat workflows are free to use.
- Implemented two-stage Deep Research: generate an investigation plan, then stream a structured report. The UI clearly states that this workflow does not browse the live web and may consume two provider requests.
- Added Live Model Switch to change provider/model without leaving the current conversation.
- Added locally persisted Model Profiles for provider, model ID, system prompt, temperature and max output tokens; profiles are included in backup/restore.
- Added Prompt Compiler to transform a rough request into a reusable structured prompt, with copy and use-in-composer actions.
- Added unit tests for model profile serialization/validation and workflow prompt templates.
- Updated Settings and documentation to describe all advanced tools as free.


## 2.4.6+21

- Update both attachment and backup pickers to the static `FilePicker.pickFiles()` API required by `file_picker` 11.x.
- Preserve the legacy SharedPreferences chat history until its SQLite migration write succeeds, avoiding data loss if the database write fails during startup.
- Correct the in-app version label and increment the Android build number to 21 so repaired builds can update version 2.4.6+20.
- Replace deprecated `Color.withOpacity()` calls with `Color.withValues(alpha: ...)` for the pinned Flutter 3.50 toolchain.
- Guard the backup-restore UI controller after the asynchronous restore in case the Settings screen is disposed.
- Perform a fresh static review of source, tests, package APIs, XML/PNG resources, and the GitHub Actions workflow. Flutter/Dart analysis, tests, and Android builds still require the CI toolchain.

## 2.4.6+20

- Fix Office Open XML namespace handling: DOCX, XLSX/XLSM, and PPTX extraction now searches by local element name across XML namespace prefixes. This fixes prefixed tags such as `w:p`, `w:t`, and `a:t` being skipped.
- Add explicit DOCX namespace-prefix and PPTX slide-text regression tests.
- Pin `archive` to 4.7.1 rather than allowing a just-published 4.8.0 resolution before the first lockfile has been committed.
- Update the audit and Persian Codespaces guide to match the actual source revision and archive filename.

## 2.4.5+19

- Switched to the established `pdfrx` 2.13.1 release; checked the exact PDF document, page text, and raw-text APIs against the versioned API reference.
- Initialize PDFium before showing the app UI and retry after a transient failure; PDF support failure no longer prevents the rest of the app from opening.
- Make provider endpoint migration tolerant of invalid legacy URLs while requiring a fresh API key before changing the endpoint.
- Read imported backups from picker bytes instead of assuming Android always returns a filesystem path.
- Set Flutter 3.50 legacy Gradle compatibility flags explicitly before checking the generated Android toolchain.
- Fix a repeated copy-to-clipboard confirmation.

## 2.4.4+18

- Pinned CI to Flutter 3.50.4 instead of 3.50.0 to include Android build regressions fixed by later 3.50 hotfixes.
- Replaced the low-confidence PDF extraction dependency with `pdfrx`, using PDFium native assets packaged at build time.
- Reset failed PDF engine initialization futures so transient failures can be retried.
- Hardened backup restore: reject duplicate profile names and oversized message/attachment structures, canonicalize provider endpoints, and detach conversations from missing or mismatched profiles.
- Abort replace-restore when a stale API credential cannot be deleted from secure storage.
- Delete provider credentials before mutating the in-memory profile list.
- Add Android Text-to-Speech package-visibility query alongside speech recognition.
- Add provider endpoint identity tests for HTTPS validation, host normalization, and case-sensitive paths.
- Refresh Persian setup, troubleshooting, feature, and audit documentation.

## 2.4.3+17

- Fixed the private-release signing mutation so the generated Flutter template's later debug signing assignment cannot override the release keystore configuration.
- Added the resolved `pubspec.lock` to the CI artifact so the first successful dependency resolution can be committed and used to make subsequent builds repeatable.
- The release-signing patch was smoke-tested against two representative Gradle Kotlin DSL templates; this is not a substitute for an actual Gradle build.

## 2.4.2+16

- Fixed a compile-time type mismatch in audio-transcription tests by passing `Uint8List` values.
- Upgraded `flutter_secure_storage` to 9.2.4, which includes an Android release-build fix for its Tink dependency.
- Provider-kind changes now require a fresh API key and invalidate cached model/pricing metadata, even when the endpoint URL is unchanged.
- Pinned CI to the Flutter 3.50 toolchain and added pre-build checks for supported Android Gradle Plugin and Gradle wrapper versions.
- Regenerated every Android launcher density and adaptive foreground from the exact 1536x1536 user-provided icon; added a round adaptive icon resource.

## 2.4.0+14

- Added local text extraction for PDF, DOCX, XLSX, XLSM, and PPTX attachments.
- Added ZIP central-directory preflight checks for Office documents, including entry-count and expanded-size limits; rejects encrypted and ZIP64 Office archives.
- Added OpenAI audio-file transcription for supported audio containers, with a five-minute request timeout, API-key redaction, and redirect protection.
- Added a mocked audio-transcription test and document extraction tests.
- Added attachment batch-size checks before extraction and maintained per-file limits.
- Fixed chat deletion/clear-history persistence ordering so earlier queued writes cannot restore deleted conversations.
- Added an 80 MB export limit for full JSON backups.

## 2.3.0+13

- Added conversation search, rename, edit-and-resend, regenerate, and Markdown export.
- Added multiple provider profiles, model favorites, usage and cost tracking, JSON backup/restore, CSV export, and light theme.

## 2.4.1

- Replaced all launcher icon densities and branding asset with the user-provided TroLAí logo.
- Added Android adaptive launcher icon resources and installed them in the GitHub Actions workflow.
- Added step-by-step GitHub Codespaces ZIP extraction, commit, and push instructions in Persian.

## 2.4.6+22

- Added server-verified TroLAí Lifetime Pro activation using an opaque token stored in Android secure storage.
- Added Pro license activation UI in Settings and locked Pro tool chips inside Chat.
- Added a Netlify Owner dashboard with one-time license generation, status listing, and revocation.
- Added Netlify Blobs-backed conditional writes to prevent the same Lifetime code being activated on multiple installations.
- Added a GitHub Actions variable for the public license Function URL.
