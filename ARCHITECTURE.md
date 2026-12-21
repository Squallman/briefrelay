# BriefRelay Architecture

> **Status:** Proposed architecture. Nothing described here is implemented yet.
> Statements about dependencies, source formats and platform behavior are design
> assumptions to check during implementation unless marked as validated.

## Table of contents

1. [Purpose and scope](#1-purpose-and-scope)
2. [Architectural principles](#2-architectural-principles)
3. [System context](#3-system-context)
4. [Component architecture](#4-component-architecture)
5. [Profiles and isolation](#5-profiles-and-isolation)
6. [Source events and incremental processing](#6-source-events-and-incremental-processing)
7. [Source connectors](#7-source-connectors)
8. [Read state tracking](#8-read-state-tracking)
9. [Source metadata and policies](#9-source-metadata-and-policies)
10. [Analysis engine](#10-analysis-engine)
11. [Notifications and external integrations](#11-notifications-and-external-integrations)
12. [Processing lifecycle and data flow](#12-processing-lifecycle-and-data-flow)
13. [Conceptual data model](#13-conceptual-data-model)
14. [Failure handling and health monitoring](#14-failure-handling-and-health-monitoring)
15. [Distribution and platform constraints](#15-distribution-and-platform-constraints)
16. [Security and privacy boundaries](#16-security-and-privacy-boundaries)
17. [MVP scope](#17-mvp-scope)
18. [Future roadmap](#18-future-roadmap)
19. [Open architectural decisions](#19-open-architectural-decisions)
20. [Prior work and third-party code](#20-prior-work-and-third-party-code)
21. [Implementation status and deviations](#21-implementation-status-and-deviations)

---

## 1. Purpose and scope

BriefRelay is a native macOS background application. It collects communication and activity events from several sources, analyzes them with a configurable AI provider, and delivers structured, actionable results to the user or to an external AI assistant.

**BriefRelay is:**

- A collector of *references* to new events, kept with checkpoints.
- An analyzer that understands events **in the context of their source** (a chat, a mailbox, a repository).
- A dispatcher of relevant summaries and operational alerts.

**BriefRelay is not:**

- A messaging client. It never sends messages through collected sources and never marks them as read.
- A chatbot or personal assistant. Broader life context, planning and reminders belong to the external assistant.
- An archive. The source apps and APIs remain the source of truth.

Tagline: **Turn information into actionable insights.**

## 2. Architectural principles

| Principle | Consequence |
|---|---|
| Privacy by design | Message bodies are fetched only when needed and kept in memory only. The database stores references and results. |
| Read-only sources | Source databases are opened read-only. No API call may change read state. |
| Explicit consent | Login items, app auto-launch and external AI processing each need an explicit opt-in. |
| Modular monolith | One app process with strict module boundaries. Helper processes only where a connector needs one. |
| Profile isolation | One SQLite database and one Keychain namespace per profile. No sharing between profiles by default. |
| Fault isolation | Each connector, the analysis engine and each notification channel fail independently. |
| Incremental and idempotent | Checkpoints per stream, transactional advancement, deduplication on stable keys. |
| Provider independence | AI providers, notification channels and connectors sit behind protocols. |
| Minimal dependencies | Prefer Apple frameworks. Add third-party libraries only with a clear reason and a license review. |
| Testability | Every external boundary (source, provider, channel, clock, filesystem) can be replaced in tests with synthetic data. |

Infrastructure that is deliberately **excluded**: Kubernetes, Kafka, Redis, external database servers, independently deployed microservices, and a user-facing CLI.

## 3. System context

```mermaid
flowchart LR
    user([User])

    subgraph mac["User's Mac"]
        br["BriefRelay<br/>(menu bar app)"]
        wa["WhatsApp Desktop<br/>local database"]
        vb["Viber Desktop<br/>local database"]
        vh["Viber helper<br/>(C++/Qt, internal)"]
        cc["Claude Code CLI<br/>(local subprocess)"]
        kc[("macOS Keychain")]
    end

    tg["Telegram<br/>(MTProto / TDLib)"]
    mail["Email provider<br/>(e.g. Gmail API)"]
    ai["AI provider backend<br/>(Anthropic via Claude Code)"]
    bot["Telegram Bot API"]
    ext["External AI assistant<br/>(via email)"]

    user <--> br
    br -- read-only --> wa
    br --> vh -- read-only --> vb
    br -- read-only, no read receipts --> tg
    br -- read new mail, send summaries --> mail
    br --> cc --> ai
    br --> bot --> user
    mail --> ext
    br <--> kc
```

**Trust boundaries:** the user's Mac is trusted. Source content is **untrusted data**. External AI providers and notification channels are third parties: content sent to them leaves the device and is subject to their policies.

## 4. Component architecture

```mermaid
flowchart TB
    subgraph UI["Application UI (SwiftUI + AppKit)"]
        menubar[Menu bar extra]
        settings[Settings & profile windows]
        diag[Health & activity views]
    end

    subgraph Core["Application Core"]
        profiles[Profile Management]
        supervisor[Service Supervisor]
        scheduler[Scheduler]
        policy[Policy Engine]
        health[Health Monitoring]
    end

    subgraph Collect["Collection"]
        connectors["Source Connectors<br/>(WhatsApp, Viber, Telegram, Email)"]
        normalize[Event Normalization]
        checkpoints[Checkpoint Management]
        readstate[Read State Tracking]
    end

    subgraph Analyze["Analysis"]
        engine[Analysis Engine]
        context[Context Resolver]
        providers["AI Provider adapters<br/>(Claude Code first)"]
    end

    subgraph Deliver["Delivery"]
        dispatcher[Notification Dispatcher]
        channels["Channels<br/>(Telegram Bot, Email)"]
    end

    persistence[("Persistence Layer<br/>GRDB / SQLite per profile")]
    keychain[("Keychain")]

    UI --> Core
    supervisor --> scheduler
    scheduler --> connectors
    scheduler --> engine
    scheduler --> dispatcher
    connectors --> normalize --> checkpoints
    connectors --> readstate
    engine --> policy
    engine --> context --> connectors
    engine --> providers
    engine --> dispatcher --> channels
    checkpoints --> persistence
    readstate --> persistence
    engine --> persistence
    dispatcher --> persistence
    health --> persistence
    profiles --> persistence
    profiles --> keychain
    connectors --> keychain
    channels --> keychain
```

### Component responsibilities

| Component | Responsibility |
|---|---|
| **Application UI** | Menu bar extra (status, start/stop/pause), settings, profile and source configuration, policies, notification setup, health and activity views. It never shows stored message bodies, because none are stored. |
| **Application Core** | Composition root and app lifecycle. Owns long-lived services and wires modules together through protocols. |
| **Profile Management** | Creates, loads and switches profile runtimes. Resolves per-profile database paths and Keychain namespaces. |
| **Service Supervisor** | Runs the startup sequence ([§12.1](#121-startup-sequence)), starts and stops workers, reacts to sleep/wake and network changes, restarts failed workers with backoff. |
| **Scheduler** | Runs periodic jobs: collection (default every 5 minutes), read-state refresh, analysis queue draining, outbox delivery, health checks. Adds jitter and supports manual "sync now". |
| **Source Connectors** | Source-specific access behind one `SourceConnector` protocol ([§7](#7-source-connectors)). |
| **Event Normalization** | Maps source records to `SourceEvent` references with stable identifiers. |
| **Checkpoint Management** | Stores opaque, connector-defined cursors per stream and advances them in the same transaction as the event references. |
| **Read State Tracking** | Records read/unread observations separately from collection. |
| **Analysis Engine** | Creates analysis jobs, batches events, calls providers, validates structured output, stores results. |
| **Context Resolver** | Fetches bounded source history for Stage 2, within the context policy and token budget. |
| **Policy Engine** | Decides whether to collect, analyze, send to a given provider, notify, or require consent. Single point of enforcement for profile and organization restrictions. |
| **Persistence Layer** | GRDB access, migrations and schema validation per profile database. |
| **Notification Dispatcher** | Persistent outbox, retries, deduplication, routing per channel. |
| **Health Monitoring** | Status of connectors, providers and channels; error counters; content-free diagnostics. |

### Proposed module layout

Swift Package Manager targets inside one Xcode app project. Names are proposals.

```
BriefRelayApp          — app target: SwiftUI/AppKit UI, composition root
BriefRelayCore         — domain types (SourceEvent, Profile, policies), protocols
BriefRelayPersistence  — GRDB schema, migrations, repositories
BriefRelaySupervisor   — supervisor, scheduler, health monitoring
BriefRelayConnectors   — connector protocol + WhatsApp, Telegram, Email, Viber client
BriefRelayAnalysis     — analysis engine, context resolver, provider adapters
BriefRelayNotify       — outbox, dispatcher, Telegram Bot and email channels
BriefRelayTestSupport  — synthetic fixtures, fakes, in-memory databases
helpers/viber-helper   — C++/Qt helper (separate build)
```

Dependency rule: `Core` depends on nothing project-specific. Feature modules depend on `Core` and `Persistence`. Only the app target depends on everything. Connectors never import analysis or notification modules.

### Concurrency model

- Each running profile has a `ProfileRuntime` actor that owns its database pool and workers.
- Each connector instance runs in its own actor and is driven by the scheduler, so a hung or failing connector cannot block the others.
- Long-running external work (subprocesses, network) is cancellable and has timeouts. Structured concurrency (task groups) is used per collection cycle.
- Database writes go through GRDB's serialized writer. Reads use the pool's concurrent readers.

## 5. Profiles and isolation

```mermaid
flowchart TB
    subgraph App["BriefRelay process"]
        registry[("app.sqlite<br/>profile registry<br/>(non-sensitive)")]
        subgraph P1["Profile: Personal"]
            db1[("profile.sqlite")]
            kc1["Keychain namespace<br/>…/personal-uuid/*"]
            cfg1["Sources, policies,<br/>provider, destinations"]
        end
        subgraph P2["Profile: Work (future)"]
            db2[("profile.sqlite")]
            kc2["Keychain namespace<br/>…/work-uuid/*"]
            cfg2["Org restrictions,<br/>approved providers only"]
        end
    end
    registry --> P1
    registry --> P2
    P1 -. no data sharing by default .- P2
```

- **App registry** (`app.sqlite`): profile IDs, display names, enabled flags, global UI preferences. No source data, no credentials.
- **Per-profile database**: `Application Support/BriefRelay/Profiles/<profile-uuid>/profile.sqlite`, holding everything listed in [§13](#13-conceptual-data-model).
- **Per-profile Keychain items**: service names namespaced by profile UUID and purpose (for example `<bundle-id>.<profile-uuid>.telegram-bot`). Credentials never go into SQLite, `UserDefaults`, plist or configuration files.
- **Per-profile settings**: connections, accounts, metadata, collection, analysis and context policies, AI provider and model, schedules, checkpoints, analysis history, notification destinations.
- **Isolation level:** logical isolation inside one process (separate databases, Keychain namespaces and runtime actors). Process-level isolation was rejected for the MVP as unnecessary complexity. This decision can be revisited for work profiles.
- **Cross-profile rules (enforced by the Policy Engine):**
  - No profile may read another profile's database or credentials.
  - Providers and notification destinations are bound to a profile. A work profile's data can never be sent to a provider or destination configured in a personal profile.
  - Work profiles can set an organization policy: an allowlist of providers and models, an allowlist of destinations, and an optional ban on any external AI processing.
- **MVP:** only the Personal profile is created and exposed in the UI, but every repository, connector and policy API takes a profile context from the start.

## 6. Source events and incremental processing

### 6.1 `SourceEvent`

The core abstraction is a normalized **reference** to an event, not a chat message. It can represent a message, an email, an issue update, a document change, a pull or merge request update, or other activity.

```swift
// Conceptual shape — not final code.
struct SourceEvent {
    let key: SourceEventKey          // stable identity (see below)
    let kind: EventKind              // .message, .email, .issueUpdate, .documentChange, .reviewUpdate, .other
    let direction: Direction         // .incoming, .outgoing, .unknown
    let sourceTimestamp: Date?       // when the event happened at the source
    let collectedAt: Date            // when BriefRelay recorded the reference
    let senderRef: String?           // opaque source-specific sender reference
    let threadRef: String?           // reply/thread reference, if any
    let contentLocator: ContentLocator  // how to re-fetch content on demand; never the content itself
    var readState: ReadState         // .read, .unread, .unknown
    var analysisStatus: AnalysisStatus
}

struct SourceEventKey: Hashable {
    let sourceId: UUID       // configured source instance in this profile
    let accountId: String    // account within the source
    let streamId: String     // chat, channel, mailbox, repository, ...
    let externalId: String   // stable source-specific event identifier
}
```

- The profile is implied by which database the event lives in, so identity is always profile-scoped.
- `(sourceId, accountId, streamId, externalId)` is unique in the database. Inserts are idempotent (`INSERT … ON CONFLICT DO NOTHING`), which handles deduplication.
- `externalId` must be the source's stable identifier (for example a message GUID or a Gmail message ID). A local row ID is acceptable only if validation shows it is stable for the life of the record.
- `contentLocator` holds only what is needed to fetch the content again. It must not contain the content itself, previews or snippets.

### 6.2 Checkpoints

- One checkpoint per `(sourceId, accountId, streamId)`, or per account when a source exposes one account-wide change feed (for example a Gmail `historyId`).
- The cursor is an **opaque, versioned blob owned by the connector**. Its meaning differs per source: a row ID, a timestamp plus tie-breaker, a history ID or a server state token.
- **Atomicity rule:** event references and the new checkpoint are written in **one transaction**. The checkpoint never advances unless the references were stored.
- **Cursor semantics must be validated for each source.** A local primary key is not assumed to be a reliable insertion watermark: rows can be inserted out of order, IDs reused, or records rewritten during sync. If a cursor is not strictly monotonic, the connector re-reads an overlap window and relies on deduplication.
- Checkpoints are separate from message timestamps and from read state.
- **Initial setup** sets the checkpoint to the *current position*. Historical messages are not imported or analyzed. Earlier context is only fetched on demand within the context policy.
- **Invalid cursors are never reset automatically.** A cursor can become invalid, for example when the source database is rebuilt, a Gmail `historyId` expires or a schema changes. In that case the connector reports `cursorInvalid` and the stream moves through these states:
  1. **Bounded recovery (`recovering`).** Where the source allows it, the connector tries to find its last known position within strict limits. Examples: look up the last collected `externalId`, or use the last source timestamp plus a tie-breaker, scanning no more than a configured number of records or a configured time window; for Gmail, run a bounded search for messages since the last collected timestamp. Recovered events go through normal deduplication, and the new cursor is committed in the same transaction as their references.
  2. **Paused (`paused`).** If recovery is not possible, or would exceed its limits, the affected stream is paused. Other streams and connectors continue. A **synchronization gap** is recorded: stream, last valid checkpoint, time detected, reason, and the estimated range if known. The user is notified in the menu bar and, if configured, through the Telegram bot.
  3. **User decision.** Only the user can resume a paused stream, for example by explicitly re-anchoring at the current position and accepting the gap, or by keeping it paused until a connector update. The gap record is kept either way.
- Recovery never turns into a bulk historical import, and it never silently skips events.

### 6.3 Processing guarantees

- **At-least-once** collection with idempotent storage, so effectively once per event key.
- Analysis jobs and outbox entries have idempotency keys, so retries are safe.
- Each stage (collect, analyze, notify) is a persisted state machine. After a crash or restart, work resumes from stored state.

## 7. Source connectors

### 7.1 Connector protocol

```swift
// Conceptual protocol — not final code.
protocol SourceConnector: Actor {
    var descriptor: ConnectorDescriptor { get }          // id, version, capabilities
    func checkHealth() async -> ConnectorHealth          // auth, compatibility, app running, reachability
    func discoverStreams() async throws -> [StreamMetadata]
    func collect(stream: StreamRef, from cursor: Cursor?, limit: Int) async throws -> CollectionBatch
    func fetchContent(_ refs: [ContentLocator]) async throws -> [TransientContent]   // memory only
    func fetchContext(around ref: ContentLocator, window: ContextWindow) async throws -> [TransientContent]
    func refreshReadState(stream: StreamRef, events: [SourceEventKey]) async throws -> [ReadStateObservation]
}
```

- `CollectionBatch` holds `SourceEvent` references plus the next cursor. It never holds bodies.
- `TransientContent` is a non-`Codable`, non-persistable type. Its body is zeroed or released after use, and its `description` is redacted so it cannot be logged by accident.
- Capabilities declare what a connector supports: per-message read state, context fetch, an account-wide change feed, and so on.
- The application's own Telegram bot chat and its assistant/service email threads are excluded by an **exclusion filter** at the connector level, to prevent feedback loops.

### 7.2 WhatsApp (MVP)

- Reads the WhatsApp Desktop local SQLite database **read-only**: `SQLITE_OPEN_READONLY` with a URI such as `file:...?mode=ro`. Never `immutable=1`, because that would ignore committed data in the WAL.
- **Already demonstrated:** an external proof of concept (not part of this repository, see [§20](#20-prior-work-and-third-party-code)) has shown read-only access to the **live** WhatsApp Desktop database on macOS while the app was running.
- **Still needs validation:** whether messages that exist **only in the WAL** (committed but not yet checkpointed into the main database file) are reliably visible to BriefRelay's read-only connection. SQLite's read-only WAL behavior depends on the `-wal` and `-shm` files being present and accessible, and on the SQLite version and open flags. Planned validation: compare newly arrived messages before and after a WAL checkpoint, with the `-shm` file missing or unreadable, and across WhatsApp updates. Until then, WAL-only visibility is treated as an unconfirmed assumption.
- Copying the database to a temporary location is a fallback only, because it creates extra on-disk copies of message content. If it is ever used, copies must live in a private temporary directory and be deleted right after reading.
- Collection is incremental, using a cursor validated against the actual schema ([§6.2](#62-checkpoints)).
- Collection never changes WhatsApp's read/unread state. Read markers are only observed.
- Monitors whether WhatsApp Desktop is running (`NSWorkspace` / `NSRunningApplication`). An app that is not running means stale data, which is surfaced as a health warning, not an error.
- Needs **Full Disk Access** or equivalent user-granted access to another app's container. See [§15](#15-distribution-and-platform-constraints).
- Schema compatibility is checked at startup and after WhatsApp updates (expected tables and columns). On mismatch the connector stops itself and reports `incompatible`.

### 7.3 Viber (MVP)

- Access goes through a dedicated **native C++/Qt helper executable** that ships inside the app bundle (`Contents/Helpers/`).
- The helper may load compatible libraries from the **installed Viber application** where needed to read its database. It never modifies Viber, its bundle, its database or its read/unread state.
- **Predefined queries only:** the app sends a query identifier and parameters, never raw SQL. The helper allowlists its queries.
- **IPC:** a line-delimited JSON request/response protocol over stdin/stdout of a supervised child process (proposed; XPC is an alternative, see [§19](#19-open-architectural-decisions)). Each request has an ID and a timeout.
- **Keys:** any database key the helper derives or uses stays in helper memory only. It is never returned to the app, persisted, logged or included in crash or diagnostic output.
- **Read markers:** Viber may use different read-marker mechanisms for direct chats, groups and communities. The helper exposes these per conversation type, and the app treats them as observations ([§8](#8-read-state-tracking)).
- **Compatibility:** the helper reports its version and a compatibility fingerprint (Viber version plus schema check). After a Viber update the connector re-validates before collecting and disables itself on mismatch.
- **Code-signing implications:** loading libraries signed by another team into a hardened-runtime process may need the `disable-library-validation` entitlement for the helper only. This is acceptable for Developer ID distribution after review and likely unacceptable for the Mac App Store.

### 7.4 Telegram personal account (MVP)

- Uses a **personal-account client** through MTProto. **TDLib** is the leading candidate, pending a license and build review.
- The **Bot API is never used to collect personal conversations.** The bot integration ([§11.3](#113-telegram-bot)) is a separate component with separate credentials.
- **No read acknowledgements:** collection never calls APIs that mark messages as viewed or read (for example TDLib `viewMessages` or `readAllChatMentions`).
- **Online status (unverified requirement):** BriefRelay *should* keep the user's Telegram online status and "last seen" unchanged, and should not suppress push notifications on the user's other devices. This is an **unverified requirement, not a guaranteed capability**. Client options such as TDLib `online = false` may not fully prevent the account from appearing online or changing "last seen", and server behavior may change. This must be tested with a dedicated test account before release, and the result documented. Until it is verified, the UI and documentation must not promise that the online status stays unchanged.
- Supports private chats, groups, communities or forums, and channels, with **independent checkpoints per conversation** based on Telegram message IDs, which are monotonic within a chat.
- **Local client state vs the "not an archive" rule:** TDLib keeps its own local database. Message caching should be disabled where the library allows it (for example `use_message_database = false`). The TDLib directory lives under the profile directory and is treated as a session secret: encrypted with a database key stored in Keychain, excluded from diagnostics, and deleted when the source is removed.
- **API credentials:** Telegram requires an application `api_id`/`api_hash`. These must not be committed. How they are provided (user-supplied or injected at build time) is an open decision.
- Interactive login (phone number, code, 2FA password) happens only in the app UI. BriefRelay never automates or bypasses authentication.

### 7.5 Email (MVP)

- Collects new-email events. Provider-specific APIs are preferred, for example the **Gmail API** with `history.list` and a `historyId` cursor. IMAP is a generic fallback (open decision).
- Stores **minimal metadata** only: message and thread IDs, timestamp, sender reference, label or read flags as needed by policy. Subjects and snippets are not stored by default (open decision: whether a subject is acceptable as metadata).
- Fetches the body and thread history **on demand** for analysis, in memory only.
- Uses read-only scopes for collection. Sending (for assistant delivery) uses a separate, explicitly configured send capability ([§11.2](#112-external-ai-assistant-via-email)).
- Service emails exchanged with the external assistant are excluded from collection by correlation headers and address rules.
- **Gmail restricted scopes** (such as `gmail.readonly`) need Google OAuth verification and possibly a security assessment for broad distribution. For a personal build, a user-created OAuth client may be used. This is documented as a distribution risk.

### 7.6 Future connectors (not in MVP)

Jira, Confluence, GitHub, GitLab, Microsoft Teams, Slack, work email and calendar systems. The `SourceEvent` kinds and the connector protocol are designed to fit them (API-based, account-wide change feeds, no read state). They will not be implemented in the MVP.

## 8. Read state tracking

| Dimension | Values |
|---|---|
| Direction | incoming, outgoing, unknown |
| Read state | read, unread, unknown |
| Collected by BriefRelay | yes (the reference exists) |
| Analyzed by BriefRelay | pending, done, skipped, failed |

- Read state is **observed, never changed**.
- Read state changes independently of the collection checkpoint. A separate scheduled **read-state refresh** re-checks recent unread events within a bounded window (by age and count).
- Each observation records `observed_at` (when BriefRelay saw the change) and, only if the source provides it, `source_read_at`. These two times are never confused: `observed_at` is not when the user read the message.
- **Chat-level unread counters are not treated as per-message indicators.** They may be stored as stream-level metadata only.
- Connectors that cannot determine read state per message report `unknown`.

## 9. Source metadata and policies

Each stream (chat, channel, mailbox, repository, …) has metadata in the profile database:

| Field | Purpose |
|---|---|
| Display name | Shown in the UI. Sensitive: never logged or included in diagnostics. |
| User description | Context for the analysis engine (for example "Building residents' group"). |
| Category | User-defined grouping. |
| Base importance | Prior weight for classification. |
| Collection enabled | Allowlist/blocklist switch. |
| Analysis mode | `disabled`, `classificationOnly`, `contextual`, `periodicDigest` |
| Context policy | `none`, `onDemand`, `boundedAutomatic(window)` |
| Notification policy | `disabled`, `importantOnly`, `allEligible` |
| Additional instructions | User instructions passed to the analyzer as configuration, never mixed with source content. |
| External AI permission | `notDecided` (default), `allowed`, `denied`, optionally per provider. |

- **Default for new or unknown streams:** collection of references may continue, but **no content is sent to any external AI provider** until the user sets an applicable policy, either for the stream or as a source default.
- The Policy Engine evaluates in order: global profile policy → organization policy (work profiles) → source default → stream override. Its output is the effective decision and the reason, so the UI can show why something was skipped.
- Descriptions are per conversation. BriefRelay does not ask for or maintain a full personal biography.

## 10. Analysis engine

### 10.1 Provider abstraction

```swift
// Conceptual protocol — not final code.
protocol AnalysisProvider: Sendable {
    var id: ProviderID { get }
    func checkHealth() async -> ProviderHealth            // installed, version, auth, rate limit
    func analyze(_ request: AnalysisRequest) async throws -> AnalysisResponse   // validated JSON
}
```

Claude Code is the first implementation. Other providers (hosted APIs, local models) can be added without changing the engine.

### 10.2 Two-stage analysis

**Stage 1: initial analysis** (bounded batches, grouped per stream):

- Input: event content (fetched transiently), stream metadata, the effective analysis policy, user instructions.
- Output per event: importance, category, extracted facts, decisions, deadlines and changes, a short summary, and `needsContext` with a reason.

**Stage 2: contextual analysis** (only when `needsContext` is set and the context policy allows it):

- The Context Resolver fetches a **bounded** window of earlier source history (limited by message count, age and token budget).
- The relevant event is analyzed again with that context. The final structured result is stored.

Entire historical conversations are never imported by default.

### 10.3 Structured output

- Responses must be JSON that validates against a versioned schema (`analysis-result.v1`). Invalid output gets at most one repair retry, then the job is marked `invalidOutput` and counted in provider health.
- Every result stores: provider, model, prompt version, schema version, start and finish timestamps, status, error class, and token usage if available.

### 10.4 Claude Code as a managed subprocess

- Runs non-interactively (print mode) with JSON output. The executable path is located at runtime and can be set by the user, because GUI apps do not inherit shell `PATH`.
- **Mandatory subprocess requirements.** These are requirements, not best-effort options. If the installed CLI version cannot meet all of them, the Claude Code provider refuses to run.
  - **Non-persistent sessions.** No conversation transcript, session history or resumable session may be written to disk. Otherwise, analyzed message content would end up in the CLI's local session storage. Sessions are never resumed or continued.
  - **Tools disabled.** No built-in tools: no shell, file read or edit, web fetch or search, or sub-agents.
  - **MCP integrations disabled.** No MCP servers from user, project or any other configuration are loaded.
  - **Isolated configuration.** User and project settings, hooks, plugins and memory or instruction files (for example `CLAUDE.md`) are not loaded, because they could add tools, run commands or inject context.
  - Runs in an empty, private temporary working directory with no project context. The directory is deleted after each run.
  - Prompt and content are passed through **stdin**, not command-line arguments, which other processes can read.
  - Minimal environment variables, a timeout, an output size limit, and the process group is killed on cancellation.
- **Validation of the actual subprocess configuration.** Passing flags is not enough. Correctness is verified:
  - At startup, after a Claude Code update is detected, and periodically, the provider runs a **self-test** with a synthetic prompt and checks the effective configuration the CLI reports (for example the tool and MCP server lists in its structured output, where available). It also checks that no session or transcript files were created.
  - The validated CLI version and flag set are recorded. An unknown or changed version triggers re-validation before any real content is sent.
  - If validation fails, the provider fails closed: analysis is disabled and the user is notified. Collection continues.
  - The exact CLI flags and the self-test method are open decisions until checked against the installed version ([§19](#19-open-architectural-decisions)).
- **Health:** `claude --version` for installation and version, `claude auth status` for authentication where available, plus real execution outcomes (auth errors, rate limits, timeouts).
- When authentication is needed: pause analysis, notify the user, keep collecting references. **No automated credential extraction and no authentication bypass.**

### 10.5 Prompt-injection posture

- All source content is **untrusted data**. Prompts wrap it in clearly delimited data blocks and tell the model to treat it only as material to analyze.
- The analyzer has no tools and no side effects. Its only output is validated JSON, which BriefRelay interprets with fixed code paths.
- No result field can trigger an action (sending messages, running commands, changing configuration). Notification routing is decided by policy, using only constrained fields such as importance.
- Free-text fields from results are escaped or sanitized before being rendered in notifications.

## 11. Notifications and external integrations

### 11.1 Notification outbox

- Persistent `notification_outbox` table: destination, payload reference, **idempotency key** (for example a hash of the result ID and destination), status, attempt count, next attempt time, last error class.
- The dispatcher delivers with exponential backoff and jitter. Each channel fails independently. Delivered entries are kept for deduplication for a configurable period.
- Payloads are built from stored structured results (summaries, facts), **not** from original message bodies.

### 11.2 External AI assistant via email

- The first external assistant integration is email (for example to a personal assistant service such as ChatGPT Dot). No official CLI or API for the assistant is assumed.
- Sends only relevant summaries and structured events, never whole conversations.
- Each email carries a **correlation ID** (in a header and in the subject token) so asynchronous replies can be matched to the original summary. Replies are handled as a distinct event type and excluded from normal source analysis.
- **Responsibility split:** BriefRelay understands events in the context of their source. The assistant handles broader personal context, cross-project connections, planning, decisions and reminders.
- Assistant addresses are user configuration stored in the profile database. They must never appear in the repository.

### 11.3 Telegram bot

- Separate from the Telegram personal-account connector: different credentials (bot token in Keychain), different module.
- Purposes: important event notifications, health alerts, authentication warnings, sync statistics, analysis queue status, operational errors.
- Candidate commands: `/status`, `/stats`, `/important`, `/unread`, `/errors`, `/sync`, `/pause`, `/resume`.
- **Access control:** only explicitly authorized Telegram user IDs, set per profile. Messages from anyone else are ignored and counted.
- Long polling (`getUpdates`) from the Mac avoids having to expose a webhook endpoint.
- The bot chat is excluded from personal-account collection.

### 11.4 Future: read-only MCP server

An optional, read-only MCP server could let authorized AI assistants fetch extra source context on demand, within policy. It is under consideration only and **not part of the MVP**.

## 12. Processing lifecycle and data flow

### 12.1 Startup sequence

1. Load the profile registry and configuration.
2. Open each profile database. Validate schema version and run migrations. Mark the profile degraded on failure.
3. Check source authentication and connectivity for each connector.
4. Check that required desktop applications (WhatsApp, Viber) are running.
5. Launch missing applications **only if configured and authorized by the user**. Launching an app is not assumed to preserve unread state: this must be tested for each app and its limitations documented.
6. Check Claude Code installation, version and authentication, and validate the effective subprocess configuration ([§10.4](#104-claude-code-as-a-managed-subprocess)).
7. Resume collection from persisted checkpoints. Streams that are paused because of a synchronization gap stay paused until the user decides.
8. Start independent background workers (collection, read-state refresh, analysis, outbox, health).

Periodic checks re-verify processes, connector compatibility, authentication and connectivity.

### 12.2 Collection and analysis sequence

```mermaid
sequenceDiagram
    autonumber
    participant S as Scheduler
    participant C as Source Connector
    participant N as Normalization
    participant DB as Profile DB
    participant P as Policy Engine
    participant A as Analysis Engine
    participant R as Context Resolver
    participant AI as AI Provider (Claude Code)
    participant D as Notification Dispatcher
    participant Ch as Channel (Telegram Bot / Email)

    S->>C: collect(stream, cursor)
    C-->>N: raw records (in memory)
    N-->>DB: one transaction - insert event refs (dedup) + update checkpoint
    S->>A: drain analysis queue
    A->>DB: load pending event refs + stream metadata
    A->>P: evaluate(stream, provider)
    alt not permitted / consent missing
        P-->>A: skip (reason)
        A->>DB: mark skipped(reason)
    else permitted
        A->>C: fetchContent(refs) (transient)
        A->>AI: Stage 1 batch (untrusted data + policy)
        AI-->>A: JSON result
        A->>A: validate schema
        opt needsContext and policy allows
            A->>R: bounded context request
            R->>C: fetchContext(window)
            A->>AI: Stage 2 (event + context)
            AI-->>A: JSON result
        end
        A->>A: discard transient content
        A->>DB: store analysis result; enqueue outbox entry if eligible
    end
    S->>D: drain outbox
    D->>Ch: deliver (idempotency key)
    Ch-->>D: ok / error
    D->>DB: update delivery state / schedule retry
```

### 12.3 Data lifecycle

| Data | Where | Lifetime |
|---|---|---|
| Original message/email body | Memory only | Duration of one analysis call |
| Event references, metadata, timestamps | Profile DB | Retention policy (open decision) |
| Checkpoints | Profile DB | Lifetime of the source configuration |
| Read-state observations | Profile DB | Bounded window |
| Analysis jobs | Profile DB (references only) | Until completed, then pruned |
| Analysis results and summaries | Profile DB | Retention policy |
| Outbox entries | Profile DB | Until delivered plus deduplication window |
| Credentials, session keys | Keychain | Until removed by the user |
| Logs and diagnostics | Unified logging / app log | Content-free; short retention |

- If the provider is unavailable, **pending references** are kept and content is fetched again when processing resumes.
- If the source content is gone when processing resumes (message deleted, chat left), the job is marked `sourceUnavailable`. There is no retry loop.
- Summaries are **point-in-time** results. They are not reprocessed when source messages are later edited or deleted.
- **Known limitation:** previously generated summaries and delivered notifications may keep information from messages that were later deleted at the source.
- Out of MVP scope: data lineage, deletion reconciliation, historical reconstruction, archival features.

## 13. Conceptual data model

Per-profile database (conceptual, not a final schema):

```mermaid
erDiagram
    SOURCE ||--o{ ACCOUNT : has
    ACCOUNT ||--o{ STREAM : contains
    STREAM ||--o{ SOURCE_EVENT : produces
    STREAM ||--o| CHECKPOINT : "tracked by"
    ACCOUNT ||--o| CHECKPOINT : "account-wide feed"
    STREAM ||--|| STREAM_POLICY : "configured by"
    SOURCE_EVENT ||--o{ READ_STATE_OBSERVATION : "observed as"
    SOURCE_EVENT }o--o{ ANALYSIS_JOB : "referenced by"
    ANALYSIS_JOB ||--o| ANALYSIS_RESULT : produces
    ANALYSIS_RESULT ||--o{ NOTIFICATION_OUTBOX : "delivered via"
    DESTINATION ||--o{ NOTIFICATION_OUTBOX : targets
    PROVIDER_CONFIG ||--o{ ANALYSIS_JOB : "executed by"

    SOURCE {
        uuid id PK
        string connector_type
        string connector_version
        bool enabled
        string keychain_ref "reference only, no secret"
    }
    ACCOUNT {
        uuid id PK
        uuid source_id FK
        string external_account_ref
    }
    STREAM {
        uuid id PK
        uuid account_id FK
        string external_stream_id
        string kind "chat, group, channel, mailbox, repo"
        string display_name "sensitive"
        string description
        string category
        int base_importance
        int unread_count_hint "stream-level only"
    }
    STREAM_POLICY {
        uuid stream_id PK
        bool collection_enabled
        string analysis_mode
        string context_policy
        string notification_policy
        string external_ai_permission
        string instructions
    }
    CHECKPOINT {
        uuid id PK
        uuid stream_id FK
        blob cursor "opaque, versioned"
        int cursor_version
        string status "active, recovering, paused"
        datetime updated_at
    }
    SOURCE_EVENT {
        int id PK
        uuid stream_id FK
        string external_id "unique per stream"
        string kind
        string direction
        datetime source_timestamp
        datetime collected_at
        blob content_locator "no content"
        string read_state
        string analysis_status
    }
    READ_STATE_OBSERVATION {
        int id PK
        int event_id FK
        string state
        datetime observed_at
        datetime source_read_at "nullable"
    }
    ANALYSIS_JOB {
        uuid id PK
        string stage "1 or 2"
        string status
        int attempts
        datetime next_attempt_at
        string error_class
    }
    ANALYSIS_RESULT {
        uuid id PK
        uuid job_id FK
        string provider
        string model
        string prompt_version
        string schema_version
        int importance
        string category
        json structured_result "summary, facts, deadlines"
        datetime created_at
    }
    PROVIDER_CONFIG {
        uuid id PK
        string provider_type
        string model
        string keychain_ref
    }
    DESTINATION {
        uuid id PK
        string channel "telegramBot, email"
        string address_ref "user config"
        bool enabled
    }
    NOTIFICATION_OUTBOX {
        uuid id PK
        uuid result_id FK
        uuid destination_id FK
        string idempotency_key UK
        string status
        int attempts
        datetime next_attempt_at
    }
```

Also planned, not shown: `sync_gap` (stream, last valid checkpoint, detected time, reason, estimated range, resolution chosen by the user), `health_event` (component, severity, error class, timestamp, no content), `schema_migrations` (managed by GRDB), and `correlation` (outbound assistant emails ↔ results).

**Database encryption at rest** (for example SQLCipher) is an open decision. FileVault is the baseline for the MVP.

## 14. Failure handling and health monitoring

| Failure | Behavior |
|---|---|
| One connector fails (exception, timeout, incompatibility) | That connector is marked degraded and retried with backoff. Other connectors continue. |
| Source app not running | Health warning. Optional auto-launch if authorized. Collection continues from persisted data where possible. |
| Source schema or app update incompatible | Connector disables itself, reports `incompatible` and notifies the user. Nothing is guessed. |
| Cursor invalid | Bounded recovery. If that fails, pause the affected stream, record the synchronization gap and notify the user. No automatic reset ([§6.2](#62-checkpoints)). |
| Claude Code configuration validation fails | Analysis with that provider is disabled (fails closed) and the user is notified. Collection continues ([§10.4](#104-claude-code-as-a-managed-subprocess)). |
| AI provider unavailable or rate-limited | Analysis paused with backoff. References keep accumulating. |
| AI authentication expired | Analysis paused, user notified (menu bar plus bot if available). No retries until re-authenticated. |
| Invalid structured output | One repair retry, then `invalidOutput`. Counted in provider health. |
| Analysis timeout | Subprocess killed. Retry with backoff and a smaller batch. |
| Notification channel failure | Outbox retry with backoff. Other channels unaffected. |
| Network loss | Detected with `NWPathMonitor`. Network-dependent workers are suspended and resumed on reconnect. |
| Sleep/wake | Workers paused on `willSleep` and resumed on `didWake` with a catch-up cycle. Missed intervals are not replayed one by one. |
| App crash or update or restart | All state is persisted. Startup sequence resumes from checkpoints, job states and outbox. |
| Database unavailable or migration failure | Profile marked failed. Other profiles continue. The user sees a clear error. |

**Error taxonomy:** authentication, transient (network, rate limit, timeout), configuration, incompatibility, invalid output, internal. Only transient errors are retried automatically.

**Provider health tracks:** availability, Claude Code installation and version, subprocess configuration validation, authentication status and expiry where available, rate limits, network failures, timeouts and invalid outputs.

**Diagnostics** contain counters, states, error classes, versions and durations. They never contain message bodies, chat names, addresses, tokens or keys.

## 15. Distribution and platform constraints

- **First target:** a personal MacBook. Later possibly a dedicated always-on Mac mini.
- **Form:** a menu bar app (`MenuBarExtra` / `NSStatusItem`) that runs without a main window. It is registered as a login item with `SMAppService` only after explicit consent.
- **Likely distribution:** a Developer ID signed, hardened-runtime, notarized app.
- **Mac App Store:** **not assumed.** Expected conflicts:
  - The App Sandbox blocks reading other apps' containers (WhatsApp, Viber). Full Disk Access is a user grant for non-sandboxed apps.
  - Running an external executable (the Claude Code CLI) from a sandboxed app is restricted.
  - Loading proprietary third-party libraries from another app (Viber helper) needs relaxed library validation.
  - The App Store review may object to reading other messaging apps' data.
- **Updates:** the app must survive updates (persisted state, schema migrations). The update mechanism (for example Sparkle) is an open decision.
- **Permissions UX:** the app guides the user through Full Disk Access, Keychain prompts, login-item consent and app auto-launch consent, and detects missing permissions as health states.

## 16. Security and privacy boundaries

```mermaid
flowchart LR
    subgraph Device["Trusted: user's Mac"]
        subgraph Proc["BriefRelay process"]
            mem["Transient content<br/>(memory only)"]
            db[("Profile DB<br/>refs, metadata, results")]
        end
        kc[("Keychain<br/>credentials")]
        helper["Viber helper<br/>(keys stay here)"]
        claude["Claude Code subprocess<br/>(no tools, no MCP,<br/>no session persistence)"]
    end
    srcs["Sources<br/>(untrusted content)"]
    aiP["AI provider<br/>(third party)"]
    out["Notification channels<br/>(third party)"]

    srcs -- read-only --> Proc
    helper -- query results only --> Proc
    mem -- policy-approved content --> claude -- network --> aiP
    db -- summaries only --> out
```

- **Content boundary:** original content exists only in memory inside the process and in the provider request. It is never written to the database, logs, crash reports or diagnostics.
- **External boundary:** content goes to an AI provider only after the Policy Engine allows it, per profile, provider and stream. **BriefRelay is never described as fully offline or fully private when an external AI provider receives content.**
- **Credential boundary:** all secrets live in Keychain. The database stores Keychain references only. Viber keys never leave the helper.
- **Instruction boundary:** source content can never cause actions ([§10.5](#105-prompt-injection-posture)).
- **Access boundary:** bot commands come only from authorized user IDs. Assistant replies are matched by correlation ID.
- **Logging:** `os.Logger` with privacy annotations. Every dynamic value is `.private` by default. A lint or test checks that `TransientContent` and display names are never interpolated into logs.
- **Repository boundary:** this public repository contains no real data, credentials or personal identifiers ([AGENTS.md](AGENTS.md)).

## 17. MVP scope

**In scope**

- Personal profile only (multi-profile-ready architecture).
- Menu bar app: start, stop and pause; login item with consent; settings; health view.
- Connectors: WhatsApp, Viber (with helper), Telegram personal account, email (one provider API).
- `SourceEvent` model, checkpoints, deduplication, read-state tracking.
- Policy Engine with per-stream metadata and consent gating.
- Claude Code provider; two-stage analysis; JSON schema validation.
- Notification outbox; Telegram bot (authorized IDs, core commands); email delivery to an external assistant with correlation IDs.
- Health monitoring and content-free diagnostics.

**Out of scope**

- Work profiles and organization policies (designed for, not built).
- Future connectors (Jira, Confluence, GitHub, GitLab, Teams, Slack, calendars, work email).
- MCP server.
- Data lineage, deletion reconciliation, historical import, archival.
- Mac App Store distribution.

## 18. Future roadmap

1. Work profiles with organization policies and provider and destination allowlists.
2. Work-tool connectors (GitHub/GitLab, Jira/Confluence, Slack/Teams, calendar).
3. Additional analysis providers (hosted API, local model).
4. Periodic digests with richer grouping.
5. Optional read-only MCP server for authorized assistants.
6. Always-on Mac mini deployment profile (headless-friendly operation, remote health via the bot).

## 19. Open architectural decisions

| # | Decision | Options / notes |
|---|---|---|
| 1 | Viber helper IPC | stdin/stdout JSON (simple, proposed) vs XPC service (native, better lifecycle, more setup). |
| 2 | Telegram client library | TDLib (license, build size, local database behavior) vs another MTProto implementation. |
| 3 | Telegram `api_id`/`api_hash` provisioning | User-supplied vs build-time injection. Never committed. |
| 4 | Email access | Gmail API (restricted-scope verification) vs IMAP (generic, app passwords/OAuth). |
| 5 | Email sending for assistant delivery | Provider API send vs SMTP. Which account sends. |
| 6 | Email metadata minimization | Whether subject lines may be stored. |
| 7 | WhatsApp WAL visibility | Read-only access to the live database is demonstrated in an external proof of concept. Visibility of WAL-only messages is not yet validated. Fallback: short-lived temporary snapshot (privacy cost). |
| 8 | Cursor semantics per source | To be validated against real schemas, using synthetic reproductions in tests. |
| 9 | Retention periods | Event references, results, outbox history, health events. |
| 10 | Database encryption at rest | FileVault only vs SQLCipher (dependency, key management). |
| 11 | Claude Code invocation contract | Exact flags for non-persistent sessions, disabled tools, disabled MCP, isolated settings, structured output and auth status. Self-test method for checking the effective configuration. Version pinning strategy. |
| 12 | Auto-launch of source apps | Effect on unread state per app must be tested before enabling by default. |
| 13 | Update mechanism | Sparkle vs manual. |
| 14 | License and distribution model | Undecided. No project license yet. |
| 15 | Dependency licensing | GRDB, TDLib, Qt (LGPL obligations for the helper), and any Viber library reuse must be reviewed. |
| 16 | Telegram online status | Whether the personal-account client can avoid changing online status and "last seen" is unverified. Needs testing with a test account. |

## 20. Prior work and third-party code

- Experimental Python inspectors for WhatsApp and Viber, including a native Viber C++/Qt helper, showed that read-only local extraction is feasible on macOS. This includes read-only access to the live WhatsApp Desktop database. WAL-only message visibility has not yet been validated ([§7.2](#72-whatsapp-mvp)). They are **reference implementations only**. They are not integrated and not part of this repository.
- No prototype code, runtime files, personal data or local databases are copied into this repository as part of the documentation work.
- When code is imported or adapted later, its third-party license notices must be preserved (for example in `THIRD_PARTY_NOTICES.md` and in file headers where required), and its license must be checked for compatibility first.

## 21. Implementation status and deviations

This section records what is implemented and where the implementation differs from the design above. Update it with every milestone.

### 21.1 Foundation milestone (implemented)

- **Modules:** `BriefRelayCore` (domain types, no dependencies), `BriefRelayPersistence` (GRDB), `BriefRelaySupervisor` (lifecycle), `BriefRelayApp` (menu bar UI, composition root), plus the test-only `BriefRelayTestSupport`.
- **Domain:** `ProfileID`, `Profile`, `SourceID`, `Source`, `ConnectorType`, `StreamKey`, `SourceEventKey`, `SourceEvent`, `ContentLocator`, `Cursor`, `CheckpointScope`, `Checkpoint`, `CheckpointStatus`, `CollectionBatch`, `CommitResult`, `AnalysisPolicy`. `ContentLocator` and `Cursor` redact their descriptions.
- **Storage:** `app.sqlite` (profile registry) and `Profiles/<uuid>/profile.sqlite` (WAL mode), in directories with `0700` permissions. Migrations: `v1_profiles` (registry), `v1_initial` (profile). A database written by a newer schema is refused (`schemaTooNew`).
- **Transactional commit:** `EventReferenceStore.commit(_:)` validates the batch, inserts references with `ON CONFLICT DO NOTHING`, and upserts the checkpoint in one GRDB write transaction. It refuses paused checkpoints and stale base cursors.
- **Lifecycle:** `ServiceSupervisor` runs startup steps 1–2 of §12.1 (load profiles and create the default Personal profile; open and validate each profile database). A failing profile does not stop the others.
- **Tests:** 33 tests (Swift Testing), all using synthetic data and temporary directories. They cover profile isolation, deduplication, checkpoint atomicity (including injected mid-batch failures), paused or stale checkpoints, policy defaults, and supervisor lifecycle.

### 21.2 Deviations from the design

| # | Area | Design | Implementation | Reason / follow-up |
|---|---|---|---|---|
| 1 | Project format | Xcode app project (§4) | Swift package (`Package.swift`) plus `scripts/build-app.sh`, which wraps the executable into an ad-hoc-signed `.app` with `Support/Info.plist` | Xcode was not installed in the development environment, only the Command Line Tools. Xcode opens the package directly. An Xcode project is still needed for distribution signing, entitlements, hardened runtime, notarization, `SMAppService` login items and bundled helpers. |
| 2 | Module set | Connectors, Analysis and Notify modules (§4) | Not created yet | Out of scope for this milestone. They will be added with their first implementation, not as empty targets. |
| 3 | `ProfileRuntime` | Actor (§4) | `Sendable` struct holding the profile and its database | It has no mutable state yet. It becomes an actor once it owns workers. |
| 4 | Scheduler and workers | Periodic workers, sleep/wake handling (§4, §14) | Not implemented. Pause and Resume only change service state. | There is nothing to schedule until connectors exist. |
| 5 | Startup steps 3–8 | §12.1 | Not implemented | They depend on connectors, the AI provider and workers. |
| 6 | Account and stream tables | `ACCOUNT`, `STREAM`, `STREAM_POLICY` entities (§13) | Streams are identified by composite keys `(source_id, account_id, stream_id)` on `source_event`, `checkpoint` and `analysis_policy`. Account-wide checkpoints store `stream_id = ''`. | Stream metadata (name, description, category, importance) arrives with the first connector. Stream IDs are validated as non-empty, so `''` cannot collide. |
| 7 | `AnalysisPolicy` scope | Stream policy includes collection and notification policy (§9) | `AnalysisPolicy` holds analysis mode, context policy, external AI permission and instructions only | Collection and notification policies will be separate types when their consumers exist. The default is the most restrictive policy. |
| 8 | Read-state history | `READ_STATE_OBSERVATION` (§13) | Current `read_state` column on `source_event` only | Observation history comes with read-state refresh (§8). |
| 9 | `sync_gap`, `health_event` | Planned tables (§13) | Not created | They come with recovery handling (§6.2) and health monitoring (§14). |
| 10 | Addition: profile binding | — | `profile_binding` singleton table: a profile database refuses to open under a different profile ID | Guards against misplaced or swapped database files (§5). |
| 11 | Addition: optimistic checkpoint check | — | `CollectionBatch.baseCursor` must equal the stored cursor | Prevents a stale or concurrent collection pass from moving a checkpoint backwards. |
| 12 | Test framework | Not specified | Swift Testing (`import Testing`) | XCTest is not available with the Command Line Tools. Swift Testing works with both Xcode and the Command Line Tools. |
| 13 | Debug data directory | Not specified | `BRIEFRELAY_DATA_DIRECTORY` overrides the storage root in **debug builds only** | Local verification without touching real application data. Compiled out of release builds. |
| 14 | Bundle identifier | Not specified | Placeholder `com.example.BriefRelay` | It must be replaced before distribution signing. Keychain service names (§5) will derive from the final identifier. |
| 15 | Minimum macOS | Not specified | macOS 14 | Needed for `MenuBarExtra` with the Observation framework (`@Observable`). |

### 21.3 Known limitations of the foundation

- SQLite database files are created with the process umask (typically `0644`). They are protected by the `0700` parent directories. Tighter file modes can be added when the Xcode project and sandboxing decisions are made.
- With the Command Line Tools toolchain, an incremental test build after a failed build once reported the Swift Testing macro plugin as missing; `swift package clean` resolved it.
