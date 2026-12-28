# AGENTS.md

Forge Inbox: macOS menu bar app (SwiftUI MenuBarExtra, LSUIElement) polling forge notification APIs → local notifications. iOS/iPadOS later.
Repo: https://github.com/heaths/forgeinbox (lowercase). Built-in OAuth apps (device flow, no secret, refresh tokens) in `AppConfiguration.gitHubClientID` (github.com, token expiration on) and `gitLabClientID` (gitlab.com); `giteaComClientID` (gitea.com: authorization code + PKCE, loopback redirect) and `codebergClientID` (codeberg.org); users may enter their own client ID for any host.

## Workflow
- Build/test via Xcode MCP (BuildProject, RunAllTests). Kit tests: `swift test` in `Packages/<Kit>` (needs sandbox off); add new Kits to `test.yml`.
- Project file is `ForgeInbox.xcodeproj/project.xcproj` (new text format). Use Xcode MCP build-setting tools for settings. Local package links may be hand-edited: add the path to `packages` and the product to the app target's `package-product-members`, then build. Target add/remove: ask user to do in Xcode.
- Folders under `ForgeInbox/`, `ForgeInboxTests/` are synchronized: new files auto-join targets.

## Release/CI
- Human docs (flow, secrets, renewals): `CONTRIBUTING.md`; keep it in sync when workflows, env names, vars or secrets change.
- `l10n.yml` (env `tolgee`, `TOLGEE_API_KEY`): Tolgee push/pull/status; Node tooling in root `package.json` (`npm run l10n:*`, `lint:markdown`).
- `v*` tag → `release.yml`: test (calls `test.yml`) → signing (env `signing`) → release (env `github`) ∥ brew (calls `brew.yml`, env `homebrew`). Commit + build date via `FORGE_INBOX_COMMIT`/`FORGE_INBOX_BUILD_DATE` → `Config/ForgeInbox-Info.plist` (merged with the generated plist) → `BuildInfo` (About pane).
- Versions: release passes `MARKETING_VERSION` (tag minus `v`) and `CURRENT_PROJECT_VERSION` (run number) to `xcodebuild` as overrides; the project file isn't changed. The project's `MARKETING_VERSION` (app target) is only for local builds: bump it to the next planned release after tagging so dev builds don't claim a shipped version. Build number, Kits (no versions), test target `MARKETING_VERSION` and the cask (`brew.yml` sets it from the tag) need no bumps.
- Release config: manual Developer ID signing on the app target only; never pass signing/profile settings to `xcodebuild` (they hit package targets).
- Runner label `xcode-27` (also in `.github/actionlint.yaml`); Xcode path hard-coded in `test.yml`, `vars.XCODE_VERSION` in release. Pin actions to commit SHAs.

## Layout
- `ForgeInbox/App/` entry point, MenuBarExtra, DI wiring.
- `ForgeInbox/Models/` InboxItem, Account, ForgeKind, ItemKind/State/Reason.
- `ForgeInbox/Adapters/` ForgeAdapter protocol (actor per account; holds items+validators together in memory) + one adapter per Kit.
- `ForgeInbox/Polling/` InboxStore (items per account, refresh, optimistic mark-read), PollEngine (per-account due times; scheduler is only a tick source), IntervalPolicy (pure wait math).
- `ForgeInbox/Intents/` App Intents + `ForgeInboxShortcuts` (App Shortcuts for Spotlight/Siri/Shortcuts). Intents get services via `@Dependency`, registered with `AppDependencyManager` in `ForgeInboxApp.init` (not for previews); leave intent structs at default `MainActor` isolation (`nonisolated` breaks `@Dependency` storage).
- `ForgeInbox/Presentation/` `sections(for:accounts:grouping:sort:filter:)` pure func + InboxGrouping/Sort/Filter.
- `ForgeInbox/UI/` `MenuBarContentView`, `Inbox/` (rows, headers, toolbar), `Components/` (ServiceIcon, StateIconView, AvatarView, MenuBarLabel: swaps MenuBarIcon and MenuBarIconUnread templates), `AddAccount/`, `Settings/`.
- `ForgeInbox/Services/<Area>/` Accounts (AccountStore), Credentials (Keychain), State (SyncedSettingsStore), Networking (api + images sessions), Authentication (loopback OAuth redirect receiver, ExternalBrowser), LaunchAtLogin, Scheduling (PollScheduler + NSBackgroundActivityScheduler), Conditions (PollConditionsProvider + Mac power/network/sleep signals); later Notifications. Platform imports only here, behind `#if os(...)`.
- `ForgeInbox/App/AppConfiguration.swift` built-in OAuth client IDs (empty = token sign-in unless the user enters one), window IDs.
- `Design/Icons/` source SVGs from plan Branding (not bundled). `IconComposer/` = layer SVGs used by `ForgeInbox/AppIcon.icon` (Icon Composer bundle; the app icon, no appiconset). Asset catalog: MenuBarIcon + MenuBarIconUnread (18pt templates, same canvas), StateIcons/* (template, currentColor→#000), ServiceIcons/GitHubMark (official Invertocat, black light / white dark; never modify or tint), GiteaLogo/ForgejoLogo/CodebergLogo (unmodified upstream SVGs, full color; Gitea/Forgejo CC BY-SA credited by `LogoCredits` in About and Add Account), TangledLogo (template, one solid color; path unchanged from `dolly.svg` in tangled.org/core; `license-brand` §3 allows it as a service icon, no credit needed).
- `Packages/<Forge>Kit/` standalone API clients (GitHubKit, GitLabKit, GiteaKit, TangledKit). GiteaKit serves Gitea, Forgejo and Codeberg. Kits share type names (`AccessToken`, `ResponseMetadata`); qualify them (`GitLabKit.AccessToken`) in files importing two or more Kits. Shape: Package.swift (macOS 14, iOS 17, tools 6.0), `Sources/<Kit>/`, `Tests/<Kit>Tests/` + `Fixtures/*.json`.

## Kit rules
- Foundation only (plus CryptoKit for PKCE). No AppKit/UIKit/IOKit/Keychain/UserNotifications, no timers, storage or caches, no inbox concepts.
- Caller passes token + conditional state per call; responses return `Response<T>` (`Conditional<T>` content + `ResponseMetadata`: validators, poll interval, Retry-After, rate limit, next page).
- Service models mirror API names/shapes; open string enums as `RawRepresentable` structs so unknown values decode.
- Every client/flow takes a required `session: URLSession` init param (never `.shared`), so app and tests can inject one.
- Tests: Swift Testing, `StubURLProtocol.makeSession { request in (.stub(request, status:headers:), data) }` (per-session handler keyed by header → parallel-safe) + recorded fixtures (200/304/429/pagination). No live tokens.

## App rules
- Target uses default `MainActor` isolation (Swift 5 mode, approachable concurrency). Mark models/protocols used off-main `nonisolated`.
- API URLSession: ephemeral, `urlCache = nil` (so 304 reaches code). Validators never persisted; only send when matching data is in memory.
- Tokens only in Keychain (synchronizable, data protection keychain; falls back to local keychain on errSecMissingEntitlement); `AccessToken` description is redacted.
- Stored token = `StoredToken.storageString`: plain value for non-expiring tokens (PATs), JSON with refresh token + expiry for OAuth, so both sync as one Keychain item. `Account.oauthClientID` records the issuing app (needed to refresh).
- `TokenProvider` (actor per account) refreshes near expiry, saves before use, reads the Keychain every call. Refresh tokens are single use: on rejection it adopts a newer synced token or waits for one; never keep or retry old refresh tokens.
- Account list: iCloud KVS (`NSUbiquitousKeyValueStore`) + UserDefaults mirror via `SyncedSettingsStore`. No SwiftData yet. Per-machine poll state stays local.
- Tests/previews inject in-memory `SyncedSettingsStore`/`CredentialStore`; never touch iCloud or Keychain.
- Store tests run real adapters on stubbed HTTP: `InboxStore(accounts:defaults:session:)` with a `Fake<Forge>` (`FakeGitHub` in `InboxStoreTests`) wrapping `ForgeInboxTests/Support/StubURLProtocol` (copy of the Kit's; Kit test targets aren't importable). Fakes are `nonisolated` `Sendable` structs: `let session` built in `init`, state in an `OSAllocatedUnfairLock` the handler captures (no `lazy`/`var` stored props). They serve list endpoints from that state; other paths 404. Use `UserDefaults(suiteName: UUID)`; await timers via hooks (e.g. `pendingClearCompleted()`), never sleep.
- Engine tests drive `PollEngine` with `ManualScheduler` (`fire()`), `TestClock` (`advance(by:)`) and `apply(_:)` for conditions (`PollEngineTests`); never wait on real timers.
- Adapter errors conform to `RetryAfterProviding` so the engine honors Retry-After / rate-limit resets, and to `SignInRequiring` so Settings (a sheet) and the menu bar banner (the `WindowID.signIn` window) offer Sign In… (OAuth) or Update Token… (PAT) via `SignInView`, which reuses the Add Account models with `init(reauthenticating:)` and rejects a different user.
- New forge: `InboxStore.makeAdapter` passes the store's `session` to the Kit client; add a `Fake<Forge>` beside `FakeGitHub`.
- Brand rules per plan (e.g. never GitHub logo as app icon; GitLab: no logo, "GitLab™" + notice). `ForgeKind.allowsLogo` false → `ServiceIcon` is an empty slot; rows omit it.
- Logging (`Services/Diagnostics/Logging.swift`): `Logger.UI.*` / `Logger.Network.*` × `auth`/`polling`/`read` (subsystems `dev.heaths.ForgeInbox.UI`/`.Network`), `Logger.Storage.sync` (`.Storage`: iCloud settings). Levels: polling `debug`, UI actions `info`, network calls `notice`/`error` (unchanged polls `info`). Identify accounts by `Account.id` (public); never log login, host, token, repo or title; item IDs `.private(mask: .hash)`; errors via `error.logDescription` (public) + `localizedDescription` (private). Wrap forge calls in `OSSignposter.auth`/`.read` `withInterval(_:account:outcome:)`, whose outcome ends the interval with a specific past-tense result ("Marked read"); no separate `emitEvent`. No logging in Kits.
- GitLab: to-dos API, PAT or device-flow OAuth (2 h tokens, refreshed); mark read = mark to-do done (needs `api` scope). Closed issues show completed when `closed_by` lists a merged MR; checked again only when the issue's `updated_at` changes (like GitHub's details cache).
- Gitea/Forgejo/Codeberg: one `GiteaAdapter` for all three kinds; self-hosted kind detected via `/api/forgejo/v1/version`. No device flow: OAuth is authorization code + PKCE with a `LoopbackRedirectReceiver` on `127.0.0.1` (needs `ENABLE_INCOMING_NETWORK_CONNECTIONS`; register redirect `http://127.0.0.1/`), 1 h tokens, refreshed. Polls check `/notifications/new` plus `since` before fetching the full list. Forgejo OAuth has no scopes (full access); tokens need notification read/write + user read.
- Tangled: undocumented `org.tangled.temp.notification.*` API (see the warning in `TangledClient.swift`; assumed OK for third parties). Handle → DID → the user's PDS; the app password goes only there, and Kit requests never follow redirects. `AppPasswordServiceTokens` (actor per account) keeps the PDS session in memory and gets a service token per method; `TangledAdapter` only sees `ServiceTokenProviding`. `Account.userID` is the DID. One item per issue/PR; mark read = `updateSeen` per notification no newer than the item (bulk methods would clear unseen ones). `getTickets` fails whole if given an old `sh.tangled.*` address. Stars/follows left out.
- Tangled OAuth (Kit done, app not: search `TODO(Tangled OAuth)`): TangledKit's `AuthorizationCodeFlow` does pushed authorization + PKCE + DPoP against the PDS's authorization server, for `atproto` plus one `rpc:` scope per `NotificationMethod`. Client ID = `https://forgeinbox.heaths.dev/oauth-client-metadata.json` (never change it: that ends every session); redirect scheme must be its host reversed (`dev.heaths.forgeinbox:/callback`). `OAuthSession` stays on one device, ends after two weeks, and is ended early if a refresh token is reused, so refreshes must never overlap. Keep one `DPoPNonces` per account.
- `docs/` is the public GitHub Pages site for forgeinbox.heaths.dev (published from `main`); keep `CNAME` and `.nojekyll`. A new `NotificationMethod` must be added to the `scope` in `docs/oauth-client-metadata.json` (a TangledKit test checks) and deployed before an app that asks for it.

## Localization
- String Catalogs: `ForgeInbox/Localizable.xcstrings`, each Kit's `Packages/<Kit>/Sources/<Kit>/Resources/Localizable.xcstrings`. Xcode extracts strings on build; don't hand-edit keys.
- Default: literals in SwiftUI APIs (`Text("Refresh")`, `Button("Open")`, `.help(...)`) are keys already. Pass a `LocalizedStringKey` param (not `String`) through custom helpers taking literals.
- Non-view strings shown to users (titles, labels, error messages): `String(localized: "...")`; in Kits add `bundle: .module`. Logs stay plain strings.
- Non-localized: `Text(verbatim:)` for user data, names, brands (GitHub, GitLab™) and code-like text.
- Add `comment:` only for ambiguous words ("None", "Type") or interpolations, with an example (`"Every \(d)"`, e.g. "Every 15 minutes"). The same key with different meanings can't be told apart; reword one.
- Plurals: prefer formatters (`Duration`/`Date`/`.formatted`). For counts write `Text("\(count) items")` and add Vary by Plural in the catalog. Never branch on `count == 1` in code.
- Interpolate only `String`/`Int` (`%@`/`%lld`); Tolgee can't convert other specifiers (`Int32` → `%d` comes back as `%%d`).
- Review: AI translations stay `needs_review`; humans review on Tolgee (project 37407, namespaces = catalog names, `.tolgeerc.json`). `l10n.yml` pushes on main (KEEP, then `Scripts/review-source-strings.mjs` marks English Reviewed since Tolgee imports all as Translated), pulls weekly into a `l10n/tolgee-sync` PR via `Scripts/merge-translations.mjs` (copies values + states only; Tolgee REVIEWED → `translated`). `Scripts/check-strings.mjs` runs in `test.yml`. New catalog: add it to `.tolgeerc.json` `push.files`.
- Screenshots (local only, not CI): after a UI change adds or changes strings, render the affected `#Preview`s in English with Xcode MCP `RenderPreview`, then for each run `npm run l10n:screenshot -- <png> --location "<View>: <Preview>" --namespace <catalog> --key <key>…` with every key it shows (same location replaces the old screenshot). Run Tolgee commands unsandboxed so the CLI login (`~/Library/Application Support/tolgee`) refreshes in place; never copy it. `RenderPreview` filenames contain U+202F before AM/PM: copy by glob (e.g. to `.build/screenshots/`) right after rendering. `npx tolgee login` can't get `screenshots.*` scopes, so `l10n:screenshot` alone reads `TOLGEE_API_KEY` from a gitignored `.env` (may be a live FIFO: never read or print it); if it's missing, ask the user.

## Code style
- Doc comments (`///`) on all public/internal API types and members: concise, one summary sentence; `- Parameters:`/`- Returns:`/`- Throws:` only when non-obvious. DocC symbol links ``Type/member``.
- `//` comments only for non-obvious code (why, not what); one or two lines.
- `// MARK: -` to section larger types. Prefer `switch` expressions, `Duration`, `async/await`, value types.
- No file header boilerplate.
