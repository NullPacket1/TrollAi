# TroLAí architecture

- `lib/state/app_state.dart`: app state (Provider), connections, threads, usage.
- `lib/services/api_service.dart`: all AI provider requests and streaming.
- `lib/services/token_guardian.dart`: history reduction before each request.
- `lib/services/chat_database.dart`: SQLite chat storage.
- `lib/services/note_links.dart`: Vault wikilink and file name rules.
- `lib/screens/app_shell.dart`: navigation (drawer on phones, sidebar on wide screens).
- `lib/screens/vault_screen.dart`: Vault notes, stored as Markdown files.
- Android and Windows project files are generated or patched in `.github/workflows`.
