# TroLAí architecture

- `lib/state/app_state.dart`: app state (Provider), connections, threads, usage.
- `lib/services/api_service.dart`: all AI provider requests and streaming.
- `lib/services/token_guardian.dart`: history reduction before each request.
- `lib/services/chat_database.dart`: SQLite chat storage.
- `lib/services/nexus.dart`: source-only retrieval and citation checks.
- `lib/screens/app_shell.dart`: navigation (drawer on phones, sidebar on wide screens).
- `lib/screens/nexus_screen.dart`: isolated workspaces.
- Android and Windows project files are generated or patched in `.github/workflows`.
