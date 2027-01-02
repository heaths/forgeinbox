# Forge Inbox

[![Translate with Tolgee](https://docs.tolgee.io/img/badges/translate-with-tolgee.svg)](https://app.tolgee.io/projects/37407/community)

Forge Inbox is a macOS menu bar app that brings your notifications from code forges like GitHub into one inbox. It checks each of your accounts in the background, marks the menu bar icon when something new arrives, and lets you open or mark items as read without leaving what you're doing.

<img src="https://raw.githubusercontent.com/heaths/forgeinbox/main/Design/screenshot.png" alt="Forge Inbox showing GitHub issues and pull requests grouped by repository" width="526">

- **One inbox for every account.** Add as many accounts as you like and see their notifications together.
- **Group and filter.** Group by repository, account, or type, and filter to just the issues, pull requests, discussions, or releases you care about.
- **See state at a glance.** Icons show whether each issue or pull request is open, closed, merged, or a draft, along with why you were notified and who was involved.
- **Mark as read.** Mark a single item or a whole group as read right from the menu. Opening an item marks it read too, except for [GitLab](#gitlab) to-dos.
- **Find items in Spotlight.** Search for items in your inbox, or use **Open Inbox Item** to browse them. Private repositories and self-hosted servers are left out unless you include them in Settings.
- **Private by design.** Tokens are kept in your keychain and only sent to the service they belong to.

## Installation

![Forge Inbox app icon](https://raw.githubusercontent.com/heaths/forgeinbox/main/Design/icon.png)

Forge Inbox requires macOS Sequoia 15.6 or later.

### Homebrew

Tap `heaths/tap` and install the cask:

```bash
brew tap heaths/tap
brew install --cask forge-inbox
```

Run `brew upgrade --cask forge-inbox` to update it.

### GitHub release

1. Download `ForgeInbox-<version>.dmg` from the [latest release][latest-release].
2. Open the disk image and drag **Forge Inbox** to the **Applications** folder.
3. Open Forge Inbox from **Applications**. It's notarized by Apple, so macOS only asks you to confirm opening an app downloaded from the internet.

Each release is built and signed on GitHub Actions. To confirm a download came from this repository, run:

```bash
gh attestation verify ForgeInbox-<version>.dmg --repo heaths/forgeinbox
```

## Supported services

| Service                                                    | Status    |
| ---------------------------------------------------------- | --------- |
| [GitHub](#github)                                          | Supported |
| [GitHub Enterprise Server](#github-enterprise-server)      | Supported |
| [GitLab™](#gitlab)                                         | Supported |
| [Gitea](#gitea-forgejo-and-codeberg)                       | Supported |
| [Forgejo, including Codeberg](#gitea-forgejo-and-codeberg) | Supported |
| [Tangled](#tangled)                                        | Supported |

GITLAB is a trademark of GitLab Inc. in the United States and other countries and regions.

Codeberg and the Codeberg Logo are trademarks of Codeberg e.V.

### GitHub

Forge Inbox shows your [notifications][github-notifications] from [GitHub]: activity on issues, pull requests, discussions and releases you're participating in or watching. Marking an item read marks its notification read.

Sign in with your browser, entering a one-time code on GitHub.com to authorize Forge Inbox, or paste a [personal access token](#github-personal-access-tokens).

If an organization restricts OAuth app access, notifications from its private repositories won't appear until an organization owner [approves Forge Inbox][github-approve-oauth-app]. You can [request approval][github-request-approval] when you authorize the app.

#### GitHub OAuth apps

To sign in with your own OAuth app instead of Forge Inbox's, open **Settings** > **Developer settings** > **OAuth Apps** > **New OAuth App** ([GitHub docs][github-create-oauth-app]) and check **Enable Device Flow**. Enter any homepage and callback URL; device sign-in doesn't use them, and Forge Inbox doesn't need a client secret. Forge Inbox asks for the `notifications` scope when you authorize it. Enter the app's client ID in **Client ID** when you add the account.

#### GitHub personal access tokens

Open **Settings** > **Developer settings** > **Personal access tokens** > **Tokens (classic)** > **Generate new token** > **Generate new token (classic)** and select the `notifications` scope. GitHub's notifications API doesn't accept fine-grained tokens. **Create a classic token on GitHub** in Forge Inbox opens this page with the scope already selected.

#### GitHub Enterprise Server

Forge Inbox's OAuth app is registered on GitHub.com, and OAuth apps only work on the instance they're registered on. To add a [GitHub Enterprise Server] account, choose **GitHub Enterprise Server** and enter your server's host name. Then either sign in with your browser using the client ID of your own [OAuth app](#github-oauth-apps) on your server ([GitHub Enterprise Server docs][ghes-create-oauth-app]), or paste a [personal access token](#github-personal-access-tokens) created on your server. An organization or enterprise owner can register the app once for everyone on the server.

### GitLab

Forge Inbox shows your [to-dos][gitlab-todos] from [GitLab]: mentions, assignments, review requests and similar items aimed at you. GitLab has no notifications API like GitHub's, so other activity on issues and merge requests you follow doesn't appear.

Opening an item doesn't mark its to-do done, so it stays in your inbox until you're finished with it. Select **Mark as Done** on an item, or **Mark All Done** on a group, when you are. To-dos marked done on GitLab, including those GitLab [marks done itself][gitlab-todos-done] when you act on them, leave your inbox at the next check.

Sign in with your browser, entering a one-time code on GitLab.com to authorize Forge Inbox, or paste a [personal access token](#gitlab-personal-access-tokens).

#### GitLab OAuth applications

To sign in with your own OAuth application instead of Forge Inbox's, select your avatar, then **Edit profile** > **Applications** > **Add new application** ([GitLab docs][gitlab-create-oauth-app]). Clear **Confidential** and select the `api` scope, which Forge Inbox needs to mark to-dos done. GitLab requires a redirect URI, but device sign-in doesn't use it; enter `http://127.0.0.1/callback`. Forge Inbox doesn't need the secret. Enter the application ID in **Application ID** when you add the account.

#### GitLab personal access tokens

Select your avatar, then **Edit profile** > **Access** > **Personal access tokens** > **Add new token** and select the `api` scope, which Forge Inbox needs to mark to-dos done. **Create a personal access token on GitLab** in Forge Inbox opens this page with the name and scope already filled in.

#### GitLab Self-Managed

Forge Inbox's OAuth application is registered on GitLab.com, and OAuth applications only work on the instance they're registered on. To add a [GitLab Self-Managed] account, choose **Self-managed** and enter your server's address, including any path it's served under. Then either sign in with your browser using the application ID of your own [OAuth application](#gitlab-oauth-applications) on your server, which needs GitLab 17.9 or later, or paste a [personal access token](#gitlab-personal-access-tokens) created on your server. Administrators can register one instance-wide application under **Admin** > **Applications** for everyone on the server.

### Gitea, Forgejo and Codeberg

[Gitea], [Forgejo] and [Codeberg] (which runs Forgejo) share one notifications API. Forge Inbox shows your unread notifications for issues, pull requests, commits and repositories you watch or take part in. Marking an item read marks its notification read.

Choose **Gitea** for gitea.com or a self-hosted Gitea server, **Forgejo** for a self-hosted Forgejo server, or **Codeberg**. For a self-hosted server, Forge Inbox detects whether it runs Gitea or Forgejo. Then sign in with your browser, or paste an [access token](#gitea-and-forgejo-access-tokens). Browser sign-in on gitea.com and Codeberg uses Forge Inbox's OAuth applications; other servers need your own [OAuth application](#gitea-and-forgejo-oauth-applications).

#### Gitea and Forgejo OAuth applications

Neither server supports device sign-in, so Forge Inbox opens the server's authorization page in your browser and receives the result on a local `127.0.0.1` port. To create an application, open **Settings** > **Applications** (`/user/settings/applications`, for example [on gitea.com][gitea-com-applications] or [on Codeberg][codeberg-applications]) and, under **Manage OAuth2 applications**, enter any name and the redirect URI `http://127.0.0.1/`, which matches any port. Clear **Confidential client**; Forge Inbox doesn't need the secret. Enter the client ID in **Client ID** when you add the account. An administrator can register one instance-wide application at `/admin/applications`. See the [Gitea][gitea-oauth2-provider] and [Forgejo][forgejo-oauth2-provider] docs.

Gitea 1.23 and later, Forgejo and Codeberg limit the token to the scopes Forge Inbox asks for: `read:notification`, `write:notification` and `read:user`.

#### Gitea and Forgejo access tokens

Open **Settings** > **Applications** and, under **Generate new token**, give **notification** read and write access and **user** read access. Give the token access to all repositories; Gitea doesn't let tokens limited to public repositories read notifications. **Create an access token** in Forge Inbox opens this page.

### Tangled

Forge Inbox shows your unread [Tangled] notifications for issues, pull requests, mentions and invitations, but not stars or follows. Marking an item read marks its notifications read on Tangled. Tangled's notification API isn't documented yet, so a change on their side may stop this from working until Forge Inbox is updated.

Choose **Tangled** and enter your full [ATProto] handle, which can be from Tangled (`alice.tngl.sh`), [Bluesky] (`alice.bsky.social`) or any other ATProto provider. Then sign in with your browser or an [app password](#tangled-app-passwords):

- **Browser** only lets Forge Inbox read your Tangled notifications and mark them read. ATProto limits how long this lasts, so you'll need to sign in again at least every two weeks, and separately on each Mac.
- **App password** allows more access, but doesn't expire and syncs between your Macs through iCloud Keychain.

To switch, add the account again with the other method.

#### Tangled app passwords

Create an app password with the provider that hosts your account. For Bluesky, open **Settings** > **Privacy and security** > **App passwords** ([on Bluesky][bluesky-app-passwords]). Forge Inbox sends it only to that provider and doesn't accept your main password.

ATProto can't limit what an app password can access, so it allows more than Forge Inbox needs. You can revoke it at any time without changing your main password.

## License

Licensed under the [MIT](LICENSE.txt) license.

[github-approve-oauth-app]: https://docs.github.com/organizations/managing-oauth-access-to-your-organizations-data/approving-oauth-apps-for-your-organization
[github-notifications]: https://docs.github.com/subscriptions-and-notifications/get-started/about-notifications
[GitHub]: https://github.com
[GitHub Enterprise Server]: https://docs.github.com/enterprise-server@latest/admin/overview/about-github-enterprise-server
[GitLab]: https://about.gitlab.com
[GitLab Self-Managed]: https://docs.gitlab.com/install/
[Gitea]: https://about.gitea.com
[Forgejo]: https://forgejo.org
[Codeberg]: https://codeberg.org
[latest-release]: https://github.com/heaths/forgeinbox/releases/latest
[gitlab-todos]: https://docs.gitlab.com/user/todos/
[gitlab-todos-done]: https://docs.gitlab.com/user/todos/#actions-that-mark-a-to-do-item-as-done
[github-create-oauth-app]: https://docs.github.com/apps/oauth-apps/building-oauth-apps/creating-an-oauth-app
[ghes-create-oauth-app]: https://docs.github.com/enterprise-server@latest/apps/oauth-apps/building-oauth-apps/creating-an-oauth-app
[gitlab-create-oauth-app]: https://docs.gitlab.com/integration/oauth_provider/
[gitea-oauth2-provider]: https://docs.gitea.com/development/oauth2-provider
[forgejo-oauth2-provider]: https://forgejo.org/docs/latest/user/oauth2-provider/
[gitea-com-applications]: https://gitea.com/user/settings/applications
[codeberg-applications]: https://codeberg.org/user/settings/applications
[github-request-approval]: https://docs.github.com/account-and-profile/setting-up-and-managing-your-personal-account-on-github/managing-your-membership-in-organizations/requesting-organization-approval-for-oauth-apps
[Tangled]: https://tangled.org
[ATProto]: https://atproto.com
[Bluesky]: https://bsky.app
[bluesky-app-passwords]: https://bsky.app/settings/app-passwords
