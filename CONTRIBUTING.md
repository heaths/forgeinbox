# Contributing to Forge Inbox

## Requirements

- **macOS 27** or later. The app runs on macOS Sequoia 15.6 or later, but the tests target macOS 27.
- **Xcode 27.2** or later. The project uses Xcode 27's text project format, which older versions can't open.

Open `ForgeInbox.xcodeproj` and run the **ForgeInbox** scheme. Debug builds sign automatically with your own team, so no certificates are needed for everyday development. The app uses the iCloud key-value store to sync accounts between Macs, so your team's App ID needs the iCloud capability: if signing fails with "doesn't include the iCloud capability", open **Signing & Capabilities** for the ForgeInbox target and let Xcode update the App ID and profile, or turn on iCloud for the App ID on the developer portal and download the profile again.

## Testing

Run the app's tests in Xcode with **Product > Test** (⌘U), or from the command line:

```bash
xcodebuild test -project ForgeInbox.xcodeproj -scheme ForgeInbox -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

Each package under `Packages/` has its own tests:

```bash
cd Packages/GitHubKit
swift test
```

```bash
cd Packages/GitLabKit
swift test
```

```bash
cd Packages/GiteaKit
swift test
```

```bash
cd Packages/TangledKit
swift test
```

The [test workflow](.github/workflows/test.yml) runs each of them for every push and pull request to `main`.

## Profiling

The app emits signposts around its network work, so Instruments can show what each poll costs in CPU time, requests and wakeups:

1. Quit any other running copy of Forge Inbox. Two copies can reuse each other's single-use refresh tokens and sign you out.
2. In Xcode, choose **Product > Profile** (⌘I). This uses the Release build, which needs the project's Developer ID certificate. Without it, set the build configuration to **Debug** under **Product > Scheme > Edit Scheme > Profile**, and don't commit that change. Debug builds always poll every minute and are less optimized.
3. Choose the **Time Profiler** template, then click **+** to add the **os_signpost**, **HTTP Traffic** and **Activity Monitor** instruments. To reuse this setup, choose **File > Save as Template**.
4. Record, wait for the launch poll, then choose **Refresh** in the app a few times.

In the os_signpost track, look under `dev.heaths.ForgeInbox.Network`:

| Category | Interval | What it shows |
| --- | --- | --- |
| `Polling` | `Poll` | One poll, with its trigger (such as `scheduled`, `wake` or `user`) and how many accounts were due. |
| `Read` | `Fetch inbox` | One account's fetch, ending with "Inbox unchanged", "Fetched inbox" or the failure. |

Select an interval to limit the other tracks to that time. "Inbox unchanged" doesn't always mean `304 Not Modified`: Codeberg, for example, sends no validators, so check the status in HTTP Traffic.

Instruments' Power Profiler doesn't support macOS. Compare CPU time and idle wakeups instead, or see the **Energy** tab in the Activity Monitor app. The app polls less often on battery, in Low Power Mode and when you're away, so keep those the same between recordings.

Don't share or commit `.trace` files. The app's own logs and signposts leave out tokens and repository names, but HTTP Traffic captures request URLs and headers, which can include both.

## Translations

Strings live in String Catalogs (`Localizable.xcstrings`) in the app and in each package. New translations are drafted by AI and marked **Needs Review**. People review them on [Tolgee](https://app.tolgee.io/projects/37407), which is open to community translation: anyone with a free Tolgee account can suggest a translation or comment, and project members accept suggestions and mark translations **Reviewed**.

The repository stays the source of truth. Xcode owns the keys, and translations come back only through pull requests.

| Tolgee | String Catalog |
| --- | --- |
| Translated (yellow) | Needs Review |
| Reviewed (green) | Translated |

The [l10n workflow](.github/workflows/l10n.yml) syncs the two:

- **push**: when catalogs change on `main`, uploads new strings and AI translations. It never overwrites a translation already in Tolgee, so reviewers' work is safe. It then marks English strings Reviewed, since they come from reviewed code; Tolgee imports everything as Translated.
- **pull**: every Monday, or by hand from the Actions tab, downloads translations and opens or updates a pull request from `l10n/tolgee-sync`. Merge it before tagging a release.
- **status**: when a `v*` tag is pushed, warns if Tolgee has translations that aren't merged yet.

`node Scripts/check-strings.mjs` runs in the test workflow. It fails on a translation whose format arguments don't match the source (`%@`, `%lld`) or is empty, and warns about missing translations and specifiers Tolgee can't convert. Interpolate an `Int` (`%lld`) or a `String` (`%@`) rather than types like `Int32` (`%d`), which Tolgee returns as literal text.

To work with Tolgee locally, install [Node.js](https://nodejs.org) 22 or later, then:

```bash
npm install
npx tolgee login
```

| Command | What it does |
| --- | --- |
| `npm run l10n:check` | Checks catalogs for broken or missing translations. |
| `npm run l10n:push` | Uploads catalogs to Tolgee. |
| `npm run l10n:review-source` | Marks English strings Reviewed in Tolgee. Uses `TOLGEE_API_KEY` if set, otherwise your `npx tolgee login`. |
| `npm run l10n:screenshot -- <png> --location <label> --namespace <catalog> --key <key>…` | Uploads a screenshot (e.g. a rendered SwiftUI preview) for the keys it shows, replacing an earlier one with the same location. Needs a [project API key](#screenshot-api-key). |
| `npm run l10n:pull` | Downloads translations and merges them into the catalogs. |
| `npm run l10n:status` | Like `l10n:pull`, but changes nothing; fails if Tolgee has translations the catalogs don't. |
| `npm run lint:markdown` | Lints Markdown. |

`l10n:pull` doesn't let Tolgee overwrite the catalogs: its export drops Xcode metadata and isn't formatted like Xcode. [merge-translations.mjs](Scripts/merge-translations.mjs) copies only translations and their states, keeps Xcode's formatting, and skips any translation whose placeholders no longer match the source.

### Screenshot API key

`npx tolgee login` can't upload screenshots, so `l10n:screenshot` reads `TOLGEE_API_KEY` from the environment or from `.env` in the repository root, which Git ignores. Create a project API key in Tolgee with only these scopes, and an expiration date:

- `keys.view`
- `translations.view`
- `screenshots.view`, `screenshots.upload`, `screenshots.delete`

The other commands don't read `.env` and keep using your login.

If you use Claude and 1Password, we suggest keeping the key in a 1Password Environment instead of a plain text file. With the [1Password plugin for Claude](https://www.1password.dev/environments/claude-plugin):

1. Ask Claude to create an Environment, such as "Forge Inbox (local)", and mount it as `.env` in the repository root. Each worktree needs its own mount.
2. Add `TOLGEE_API_KEY` to the Environment yourself in the 1Password app. Don't paste the key into the chat.
3. Ask Claude to render the previews you changed and upload them.

1Password supplies the key when the script reads `.env`, so it's never saved to disk in plain text. Claude's 1Password tools list only the names of secrets, but commands Claude runs can read `.env`, so keep the key's scopes narrow.

## Releasing

Pushing a `v*` tag builds, signs, notarizes, and publishes a release, then opens a pull request to update the Homebrew cask:

```bash
git tag v0.2.0
git push origin v0.2.0
```

The version comes from the tag (`v0.2.0` becomes `0.2.0`) and the build number from the run number, so the project doesn't change for each release. The archive also stamps the commit and build date into [ForgeInbox-Info.plist](Config/ForgeInbox-Info.plist) (`FORGE_INBOX_COMMIT`, `FORGE_INBOX_BUILD_DATE`) for Settings > About; local builds show only the version and use the executable's date. Once the release is published, merge the cask pull request on [heaths/homebrew-tap](https://github.com/heaths/homebrew-tap/pulls).

To retry a failed release, run the [release workflow](.github/workflows/release.yml) from the Actions tab with **Use workflow from** set to the tag. To update the cask for an existing release, run the [brew workflow](.github/workflows/brew.yml) by hand with the tag.

### How it flows

```mermaid
flowchart TD
    tag(["git push origin v*"]) --> release

    subgraph release["release.yml"]
        test["test<br/>calls test.yml"]
        signing["signing<br/>environment: signing"]
        publish["release<br/>environment: github"]
        brew["brew<br/>calls brew.yml"]
        test -->|tests pass| signing
        signing -->|DMG, .sha256 and dSYMs artifact| publish
        signing -->|sha256 output| brew
    end

    subgraph brewyml["brew.yml"]
        bump["bump-cask<br/>environment: homebrew"]
    end

    brew --> bump
    apple[("Apple notary service")] <-->|notarize and staple| signing
    publish -->|draft, upload, publish| gh[("GitHub Release<br/>ForgeInbox-version.dmg<br/>ForgeInbox-version-dSYMs.zip")]
    bump -->|pull request| tap[("heaths/homebrew-tap<br/>Casks/forge-inbox.rb")]
    manual(["Run brew.yml by hand"]) -.->|downloads and verifies DMG| bump
```

- **test** runs the same tests as pull requests, so a tag on a failing commit can't ship.
- **signing** runs on the `xcode-27` runner. It imports the certificate into a temporary keychain, archives the app, zips the archive's dSYMs as `ForgeInbox-<version>-dSYMs.zip` (failing if there are none), exports the app with [ExportOptions.plist](.github/release/ExportOptions.plist), packages and signs `ForgeInbox-<version>.dmg`, notarizes and staples it, then attests its build provenance. Only this job can read the Apple secrets, and it deletes them when it's done.
- **release** verifies the attestation, then creates a draft release with the DMG, its checksum and the dSYMs zip and publishes it, the order immutable releases require. Only the DMG is checksummed and attested. To symbolicate a crash report from a release, download its dSYMs zip, unzip it, and check that `dwarfdump --uuid` matches the report's binary image UUID.
- **brew** runs alongside **release** and opens a pull request on the tap with the new version and checksum. Run by hand, it downloads the published DMG and verifies its attestation instead.

### Environments, variables, and secrets

All of these are on the repository under **Settings > Environments**. There are no repository-level secrets or variables.

| Environment | Used by | What it is |
| --- | --- | --- |
| `signing` | release.yml `signing` | Holds everything Apple. Restricted to `v*` tags. |
| `github` | release.yml `release` | Gates publishing the release. Restricted to `v*` tags. Holds nothing; publishes with `GITHUB_TOKEN`. |
| `homebrew` | brew.yml `bump-cask` | Holds the tap token. No tag rule, so brew.yml can run by hand for any tag. |
| `tolgee` | l10n.yml `push`, `pull`, `status` | Holds the Tolgee API key. Restricted to `main` and `v*` tags. |

| Name | Kind | Environment | Used by | What it is |
| --- | --- | --- | --- | --- |
| `XCODE_VERSION` | Variable | `signing` | Select Xcode | Xcode to build with, e.g. `27.2`. Selects `/Applications/Xcode_<version>.app` on the runner. |
| `APPLE_TEAM_ID` | Variable | `signing` | Export | Apple Developer Team ID (`R959G63ZF6`), written into ExportOptions.plist. |
| `ASC_KEY_ID` | Variable | `signing` | Notarize | Key ID of the App Store Connect API key. |
| `ASC_ISSUER_ID` | Variable | `signing` | Notarize | Issuer ID shown above the App Store Connect API keys list. |
| `DEVELOPER_ID_P12_BASE64` | Secret | `signing` | Install signing files | `DeveloperID.p12` (Developer ID Application certificate and private key), base64-encoded. |
| `DEVELOPER_ID_P12_PASSWORD` | Secret | `signing` | Install signing files | Password set when the `.p12` was exported. |
| `PROVISIONING_PROFILE_BASE64` | Secret | `signing` | Install signing files | `ForgeInbox Developer ID` provisioning profile for `dev.heaths.ForgeInbox`, base64-encoded. Needed for the `keychain-access-groups` and iCloud key-value storage (`com.apple.developer.ubiquity-kvstore-identifier`) entitlements. |
| `ASC_API_KEY_P8` | Secret | `signing` | Notarize | Contents of `AuthKey_<KEYID>.p8`, the App Store Connect API key (Developer role) that notarytool uses. |
| `HOMEBREW_GITHUB_API_TOKEN` | Secret | `homebrew` | Checkout tap, open PR | Token that can push branches and open pull requests on heaths/homebrew-tap. |
| `TOLGEE_API_KEY` | Secret | `tolgee` | Push, pull, compare | Tolgee project API key for project 37407 with Keys (View, Create, Edit) and Translations (View, Edit, Change state) scopes. |

The signing identity (`Developer ID Application`) and profile name (`ForgeInbox Developer ID`) are fixed in the app target's Release settings and ExportOptions.plist, so they aren't variables. The tap and cask name are constants in brew.yml.

### Maintenance

What expires, and roughly when:

| What | Expires | Affects |
| --- | --- | --- |
| Apple Developer Program membership | Yearly | Signing and notarization stop working if it lapses. Renew at [developer.apple.com/account](https://developer.apple.com/account). |
| Developer ID Application certificate | About every 5 years | `DEVELOPER_ID_P12_BASE64`, `DEVELOPER_ID_P12_PASSWORD`, and the profile. Apps already signed and notarized keep working. |
| Developer ID provisioning profile | With the certificate; check with the command below | `PROVISIONING_PROFILE_BASE64`. Also regenerate it after renewing the certificate or adding a capability such as iCloud. |
| App Store Connect API key | Doesn't expire | `ASC_API_KEY_P8`, `ASC_KEY_ID`. Replace it only if it leaks or is revoked. |
| `HOMEBREW_GITHUB_API_TOKEN` | Whenever the token was set to expire | Cask pull requests. |
| `xcode-27` runner and `XCODE_VERSION` | When a new Xcode is needed | Release and test builds. |

Run the commands below from an empty folder outside the repo, such as `~/ForgeInbox-signing`, and delete it when you're done. `gh` reads each secret from standard input, so nothing lands in shell history.

#### Renew the Developer ID certificate

Only the Account Holder can create Developer ID certificates. Creating the request with `openssl` avoids Xcode, which can refuse if it shows your role as Admin.

1. Create a private key and certificate signing request:

   ```bash
   openssl genrsa -out DeveloperID.key 2048
   openssl req -new -key DeveloperID.key -out DeveloperID.certSigningRequest -subj "/CN=Forge Inbox Developer ID/C=US"
   ```

2. On [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/certificates/list), add a **Developer ID Application** certificate with the **G2 Sub-CA**, upload `DeveloperID.certSigningRequest`, and download `developerID_application.cer`.

3. Bundle the certificate and key into a `.p12`. Use Apple's `/usr/bin/openssl`: a `.p12` from Homebrew's OpenSSL 3 is rejected by `security import` as a wrong password. Enter a new generated password when asked and save it in your password manager.

   ```bash
   openssl x509 -inform der -in developerID_application.cer -out DeveloperID.pem
   /usr/bin/openssl pkcs12 -export -inkey DeveloperID.key -in DeveloperID.pem -name "Developer ID Application" -out DeveloperID.p12
   ```

4. Install it for local Release builds, and check that the identity name starts with `Developer ID Application`:

   ```bash
   open DeveloperID.p12
   security find-identity -v -p codesigning
   ```

5. Update the secrets:

   ```bash
   base64 -i DeveloperID.p12 | gh secret set DEVELOPER_ID_P12_BASE64 --env signing --repo heaths/forgeinbox
   gh secret set DEVELOPER_ID_P12_PASSWORD --env signing --repo heaths/forgeinbox
   ```

6. Regenerate the provisioning profile with the new certificate, as below.

7. Revoke the old certificate only if its private key leaked.

#### Regenerate the provisioning profile

1. On [Identifiers](https://developer.apple.com/account/resources/identifiers/list), check that `dev.heaths.ForgeInbox` has every capability the entitlements in [ForgeInbox.entitlements](ForgeInbox/ForgeInbox.entitlements) need: **iCloud** for key-value storage (no containers or CloudKit needed). Changing a capability invalidates existing profiles, including the development ones Xcode manages.

2. On [Profiles](https://developer.apple.com/account/resources/profiles/list), edit **ForgeInbox Developer ID** (or create a **Developer ID** distribution profile for `dev.heaths.ForgeInbox` with exactly that name), select the current certificate, and download it as `ForgeInbox_DeveloperID.provisionprofile`.

3. Check its expiry and that it has the iCloud key-value store entitlement, then update the secret:

   ```bash
   security cms -D -i ForgeInbox_DeveloperID.provisionprofile | plutil -extract ExpirationDate raw -
   security cms -D -i ForgeInbox_DeveloperID.provisionprofile | plutil -extract 'Entitlements.com\.apple\.developer\.ubiquity-kvstore-identifier' raw -
   base64 -i ForgeInbox_DeveloperID.provisionprofile | gh secret set PROVISIONING_PROFILE_BASE64 --env signing --repo heaths/forgeinbox
   ```

4. Open the profile to install it for local Release builds. For Debug builds, build once in Xcode so it downloads a new development profile.

#### Replace the App Store Connect API key

1. In [App Store Connect](https://appstoreconnect.apple.com/access/integrations/api), under **Users and Access > Integrations > Team Keys**, add a key with the **Developer** role. Download `AuthKey_<KEYID>.p8`; Apple only lets you download it once.

2. Check that it works, then update the secret and variables:

   ```bash
   xcrun notarytool history --key AuthKey_<KEYID>.p8 --key-id <KEYID> --issuer <ISSUER_ID>
   gh secret set ASC_API_KEY_P8 --env signing --repo heaths/forgeinbox < AuthKey_<KEYID>.p8
   gh variable set ASC_KEY_ID --env signing --repo heaths/forgeinbox --body <KEYID>
   gh variable set ASC_ISSUER_ID --env signing --repo heaths/forgeinbox --body <ISSUER_ID>
   ```

3. Revoke the old key. Apps it already notarized aren't affected.

#### Replace the Homebrew tap token

Create a [fine-grained token](https://github.com/settings/personal-access-tokens/new) for only heaths/homebrew-tap with **Contents** and **Pull requests** read and write, then paste it when asked:

```bash
gh secret set HOMEBREW_GITHUB_API_TOKEN --env homebrew --repo heaths/forgeinbox
```

If a release already ran with an expired token, run brew.yml by hand with the tag afterward.

#### Move to a new Xcode

1. Update `XCODE_VERSION` in the `signing` environment:

   ```bash
   gh variable set XCODE_VERSION --env signing --repo heaths/forgeinbox --body 27.3
   ```

2. Update the hard-coded Xcode path in [test.yml](.github/workflows/test.yml). For a new major version, also change the `xcode-27` runner label in test.yml, release.yml, and [actionlint.yaml](.github/actionlint.yaml), and the requirements at the top of this file.

### If a release fails

- **Notarization rejected:** the step prints the notary log. Usually a missing Hardened Runtime or an unsigned nested binary.
- **`codesign` can't find the certificate chain:** the runner may lack Apple's Developer ID intermediate. Import `DeveloperIDG2CA.cer` from [Apple PKI](https://www.apple.com/certificateauthority/) into the temporary keychain.
- **Exported app won't launch, or signing says the profile doesn't include an entitlement:** the entitlements and profile disagree, e.g. `keychain-access-groups`, `com.apple.developer.ubiquity-kvstore-identifier` (iCloud), or a new capability missing from the profile. Enable the capability on the App ID and regenerate the profile.
- **Accounts don't sync between Macs, though tokens do:** the released app wasn't signed with the iCloud key-value store entitlement, so it keeps accounts in `UserDefaults` only. Check with `codesign -d --entitlements - "/Applications/Forge Inbox.app"`, then regenerate the profile as above and release again. Both Macs must be signed in to the same iCloud account.
- **A bad release went out:** while immutable releases are off, delete the release and tag and push the tag again. Once they're on, tag the next version instead.
