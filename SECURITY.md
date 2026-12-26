# Security Policy

## Supported deployment

TroLAí is an Android BYOK client. This repository does not include a TroLAí backend or API-key relay. The application sends requests directly to the provider endpoint configured by the user.

## Reporting a vulnerability

Do not publish API keys, access tokens, personal chat exports, or exploit details in public issues. Report suspected vulnerabilities privately through GitHub's private vulnerability reporting feature when it is enabled for the repository.

## Security controls in this build

- HTTPS-only provider base URLs.
- No automatic redirects for requests carrying provider credentials.
- Re-entry of API keys after changing a provider endpoint URL.
- Local API-key storage through `flutter_secure_storage` on Android.
- Conversation history is stored in the app-private SQLite database; this build does not encrypt that database or exported JSON backups with a user password.
- Android backup disabled in the GitHub build workflow.
- API error text is bounded and attempts to redact bearer credentials.
- Conversation export and JSON backups exclude provider keys.
- Office documents are extracted locally with ZIP archive size and structure checks; audio files are sent only to the selected direct OpenAI endpoint for transcription. Audio transcription is not included in the chat token/cost meter.
- JSON backup restore validates endpoints and disables imported provider profiles until the owner re-enables them.
- Imported histories are detached from conflicting local endpoint profiles during merge.

## Limitations

Secure storage does not protect data on a rooted or otherwise compromised device. Local chat history and backups are not end-to-end encrypted; protect device access and store exported backups privately. Custom endpoints receive the content sent to them. Selected AI providers receive prompts, images, extracted document text, and audio-transcription requests as applicable. Users should only configure endpoints they trust, keep API keys private, and apply provider-side spending limits.
