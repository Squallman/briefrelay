# BriefRelay

**Turn information into actionable insights.**

BriefRelay is a planned native macOS information intelligence hub. It collects incoming messages, emails and activity events, decides how relevant they are, writes structured summaries, and sends the important results to you or to an external AI assistant.

It exists to reduce information overload. BriefRelay is **not** a messaging app, a chatbot, a personal AI assistant or a permanent archive of your communications. It does not depend on any one messaging platform, AI provider or assistant.

> **Status: early foundation.** A minimal menu bar app, the core domain models and per-profile SQLite storage exist. **No connectors, analysis or notifications are implemented yet.** See [Current development status](#current-development-status).

## Planned capabilities

| Capability | Status |
|---|---|
| Menu bar background app with start, stop and pause controls | **Foundation implemented** (controls change service state; no workers yet) |
| Launch at login, only with explicit user consent | Planned (MVP) |
| Profiles with isolated data, credentials and policies (Personal first) | **Storage isolation implemented** (default Personal profile, one database per profile); credentials and policy UI planned |
| WhatsApp connector (local read-only database access) | Planned (MVP) |
| Viber connector (read-only, through a native C++/Qt helper) | Planned (MVP) |
| Telegram personal-account connector (TDLib/MTProto, read state left untouched) | Planned (MVP) |
| Email connector (provider APIs such as Gmail API) | Planned (MVP) |
| Incremental collection with per-stream checkpoints | **Persistence implemented** (transactional event references and checkpoints); collection planned |
| Read/unread state tracking without changing the source | Planned (MVP) |
| Two-stage AI analysis (classification, then optional context) | Planned (MVP) |
| Claude Code CLI as the first analysis provider (replaceable) | Planned (MVP) |
| Notifications through a Telegram bot and email | Planned (MVP) |
| Summaries delivered by email to an external AI assistant | Planned (MVP) |
| Health monitoring and diagnostics, with no message content in them | Planned (MVP) |
| Work profiles with organization-specific restrictions | Future |
| Jira, Confluence, GitHub, GitLab, Teams, Slack and calendar connectors | Future |
| Optional read-only MCP server for authorized assistants | Future (under consideration) |

## Architecture overview

BriefRelay is planned as a **modular monolith**: a single self-contained macOS app with clearly separated internal modules and no external servers, brokers or user-facing CLI. Small internal helper executables are allowed where a connector needs one, such as the Viber helper.

```
Source connectors ──► Event normalization ──► Checkpoints & event references (SQLite, per profile)
                                                        │
                                                        ▼
                         Policy engine ──► Analysis engine (AI provider) ──► Structured results
                                                        │
                                                        ▼
                                          Notification outbox ──► Telegram bot / Email
```

Main modules: Application UI, Application Core, Profile Management, Service Supervisor, Scheduler, Source Connectors, Event Normalization, Checkpoint Management, Read State Tracking, Analysis Engine, Context Resolver, Policy Engine, Persistence Layer, Notification Dispatcher and Health Monitoring.

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full technical design.

## Technology stack (proposed)

- **Swift**, **SwiftUI** and **Swift Concurrency** (async/await, actors)
- **SQLite** through **GRDB**: one database per profile
- **macOS Keychain** for all credentials
- **AppKit** and **ServiceManagement** for menu bar and login-item integration
- **Swift Package Manager** for dependencies
- **C++/Qt** native helper for the Viber connector
- **TDLib** (candidate) for the Telegram personal-account connector
- **Claude Code CLI** as the first analysis provider
- **Telegram Bot API** and **email** for notifications

Third-party dependencies are proposals until their compatibility and licensing have been checked.

## Privacy principles

- **Read-only sources.** BriefRelay never modifies source apps, their databases or their read/unread state.
- **Not an archive.** Original message text is fetched only when needed, processed in memory, and never stored in BriefRelay's database, logs or diagnostics. BriefRelay stores references, metadata, checkpoints and analysis results.
- **Explicit consent.** New or unknown sources are never sent to an external AI provider until you set a processing policy for them.
- **Profile isolation.** Each profile has its own database, credentials and policies. Profiles share no data by default.
- **Credentials in Keychain only**, never in SQLite or configuration files.
- **Honest about external AI.** When an external AI provider analyzes messages, their content leaves your Mac. BriefRelay is therefore not "fully offline" or "fully private" while analysis is enabled.
- **Known limitation:** summaries and notifications are point-in-time results. They may still contain information from messages that were later edited or deleted in the source app.

## Current development status

**Implemented (foundation milestone):**

- Swift package with the `BriefRelayCore`, `BriefRelayPersistence`, `BriefRelaySupervisor` and `BriefRelayApp` modules.
- Menu bar app (no Dock icon) showing service and profile status, with Pause, Resume, Stop, Start and Quit.
- Domain models: `Profile`, `Source`, `SourceEvent`, `Checkpoint`, `CollectionBatch` and `AnalysisPolicy`.
- GRDB storage with versioned migrations: a profile registry plus a separate database per profile, bound to that profile's ID.
- Default Personal profile created on first launch.
- Event references and checkpoints committed in one transaction, with deduplication.
- Tests using synthetic data only.

**Not implemented yet:** source connectors, scheduler and workers, Keychain access, Policy Engine, analysis, notifications, login item, health monitoring.

### Build and run

Requirements: macOS 14 or later and Swift 6 (Xcode, or the Command Line Tools).

```sh
swift test                       # run all tests
scripts/build-app.sh             # build build/debug/BriefRelay.app (ad-hoc signed, local use only)
open build/debug/BriefRelay.app  # launch; the app appears in the menu bar only
```

Data is stored in `~/Library/Application Support/BriefRelay`. In debug builds, the `BRIEFRELAY_DATA_DIRECTORY` environment variable points the app at another directory, for example `open --env BRIEFRELAY_DATA_DIRECTORY=/tmp/briefrelay-dev build/debug/BriefRelay.app`.

You can also open `Package.swift` in Xcode. A dedicated Xcode project is planned (see [ARCHITECTURE.md §21](ARCHITECTURE.md#21-implementation-status-and-deviations)).

## Platform and distribution notes

The first target is a personal MacBook, with a dedicated always-on Mac mini as a possible later target. Distribution will likely be a signed and notarized app (Developer ID). **Mac App Store distribution is not assumed:** sandboxing rules, reading other apps' local databases, running external executables (such as the Claude Code CLI) and loading third-party libraries are all likely to conflict with App Store requirements. See [ARCHITECTURE.md § Distribution constraints](ARCHITECTURE.md#15-distribution-and-platform-constraints).

## Roadmap

1. **Foundation:** module skeleton, per-profile persistence, menu bar shell and supervisor *(done)*; Xcode project, Keychain access and scheduler *(next)*.
2. **Collection:** `SourceEvent` model, checkpoints and the first connector (WhatsApp, read-only), tested with synthetic fixtures.
3. **Analysis:** Claude Code provider, structured JSON validation, policy engine, two-stage analysis.
4. **Delivery:** notification outbox, Telegram bot (with an allowlist of authorized users) and email delivery.
5. **More connectors:** Telegram (TDLib), Viber (native helper) and email.
6. **Hardening:** health monitoring, sleep/wake and network resilience, diagnostics.
7. **Future:** work profiles, work-tool connectors, optional read-only MCP server.

## Prior work

Earlier experimental Python inspectors for WhatsApp and Viber, including a native Viber C++/Qt helper, showed that read-only local message extraction works on macOS. This includes reading the live WhatsApp Desktop database. Whether messages that exist only in SQLite's write-ahead log (WAL) are always visible still needs validation. These are reference prototypes only: they are **not** part of this repository and not integrated into BriefRelay.

## Contributing and security

This is a public repository. Never commit real messages, personal or corporate data, credentials, tokens, session files or databases. Use synthetic test data only. Contributors and AI coding agents must follow [AGENTS.md](AGENTS.md).

## License

No license has been chosen yet. The repository is public, but the licensing and distribution model is still undecided. Until a license is added, all rights are reserved.
