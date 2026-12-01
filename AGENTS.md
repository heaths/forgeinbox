# AGENTS.md

Forge Inbox: macOS menu bar app (SwiftUI MenuBarExtra, LSUIElement) polling forge notification APIs → local notifications. iOS/iPadOS later.
Plan (source of truth, Claude Doc): https://claude.ai/artifact/1V863Wa2uBGXa8xhZHkgBu. Read via Claude Docs connector, not web fetch.
Repo: https://github.com/heaths/forgeinbox (lowercase). GitHub OAuth App (device flow, expiring tokens) client ID in `AppConfiguration.gitHubClientID`; github.com only.

## Workflow
- Owner is learning Swift: small increments, implement only requested plan sections, stop for review.
- After finishing a plan section, add a status line directly under its heading in the plan doc: `**✅ Completed** (YYYY-MM-DD): …` or `**🚧 In progress** (YYYY-MM-DD): done X; not started Y`.
- Build/test via Xcode MCP (BuildProject, RunAllTests). Kit tests: `swift test` in `Packages/<Kit>` (needs sandbox off).
- Project file is `ForgeInbox.xcodeproj/project.xcproj` (new text format). Don't hand-edit; use Xcode MCP build-setting tools. Package links and target add/remove: ask user to do in Xcode.
- Folders under `ForgeInbox/`, `ForgeInboxTests/` are synchronized: new files auto-join targets.

## Layout
- `ForgeInbox/App/` entry point, MenuBarExtra, DI wiring.
- `ForgeInbox/Models/` InboxItem, Account, ForgeKind, ItemKind/State/Reason.
- `ForgeInbox/Adapters/` ForgeAdapter protocol (actor per account; holds items+validators together in memory) + one adapter per Kit.
- `ForgeInbox/Polling/` InboxStore (items per account, refresh, optimistic mark-read); PollEngine later.
- `ForgeInbox/Presentation/` `sections(for:accounts:grouping:sort:filter:)` pure func + InboxGrouping/Sort/Filter.
- `ForgeInbox/UI/` `MenuBarContentView`, `Inbox/` (rows, headers, toolbar), `Components/` (ServiceIcon, StateIconView, AvatarView), `AddAccount/`, `Settings/`.
- `ForgeInbox/Services/<Area>/` Accounts (AccountStore), Credentials (Keychain), State (SyncedSettingsStore), Networking (api + images sessions), LaunchAtLogin; later Scheduling, Conditions, Notifications. Platform imports only here, behind `#if os(...)`.
- `ForgeInbox/App/AppConfiguration.swift` GitHub OAuth client ID (nil = token sign-in only), window IDs.
- `Design/Icons/` source SVGs from plan Branding (not bundled). `IconComposer/` = layer SVGs used by `ForgeInbox/AppIcon.icon` (Icon Composer bundle; the app icon, no appiconset). Asset catalog: MenuBarIcon (18pt template), StateIcons/* (template, currentColor→#000), ServiceIcons/GitHubMark (official Invertocat, black light / white dark; never modify or tint).
- `Packages/<Forge>Kit/` standalone API clients (GitHubKit done; GitLabKit, GiteaKit, TangledKit later). Shape: Package.swift (macOS 14, iOS 17, tools 6.0), `Sources/<Kit>/`, `Tests/<Kit>Tests/` + `Fixtures/*.json`.

## Kit rules
- Foundation only. No AppKit/UIKit/IOKit/Keychain/UserNotifications, no timers, storage or caches, no inbox concepts.
- Caller passes token + conditional state per call; responses return `Response<T>` (`Conditional<T>` content + `ResponseMetadata`: validators, poll interval, Retry-After, rate limit, next page).
- Service models mirror API names/shapes; open string enums as `RawRepresentable` structs so unknown values decode.
- Tests: Swift Testing, `StubURLProtocol` + recorded fixtures (200/304/429/pagination). No live tokens.

## App rules
- Target uses default `MainActor` isolation (Swift 5 mode, approachable concurrency). Mark models/protocols used off-main `nonisolated`.
- API URLSession: ephemeral, `urlCache = nil` (so 304 reaches code). Validators never persisted; only send when matching data is in memory.
- Tokens only in Keychain (synchronizable, data protection keychain; falls back to local keychain on errSecMissingEntitlement); `AccessToken` description is redacted.
- Stored token = `AccessToken` JSON (`storageString`; plain text = non-expiring PAT). `GitHubTokenProvider` actor refreshes ≤5 min before expiry; refresh tokens are single use, so never refresh outside it and save before use. Device-flow refresh needs no client secret.
- Account list: iCloud KVS (`NSUbiquitousKeyValueStore`) + UserDefaults mirror via `SyncedSettingsStore`. No SwiftData yet. Per-machine poll state stays local.
- Tests/previews inject in-memory `SyncedSettingsStore`/`CredentialStore`; never touch iCloud or Keychain.
- Brand rules per plan (e.g. never GitHub logo as app icon; GitLab: no logo, "GitLab™" + notice).

## Code style
- Doc comments (`///`) on all public/internal API types and members: concise, one summary sentence; `- Parameters:`/`- Returns:`/`- Throws:` only when non-obvious. DocC symbol links ``Type/member``.
- `//` comments only for non-obvious code (why, not what); one or two lines.
- `// MARK: -` to section larger types. Prefer `switch` expressions, `Duration`, `async/await`, value types.
- No file header boilerplate.
