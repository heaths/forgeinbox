# Forge Inbox

Forge Inbox is a macOS menu bar app that brings your notifications from code forges like GitHub into one inbox. It checks each of your accounts in the background, marks the menu bar icon when something new arrives, and lets you open or mark items as read without leaving what you're doing.

<img src="https://raw.githubusercontent.com/heaths/forgeinbox/main/Design/screenshot.png" alt="Forge Inbox showing GitHub issues and pull requests grouped by repository" width="526">

- **One inbox for every account.** Add as many accounts as you like and see their notifications together.
- **Group and filter.** Group by repository, account, or type, and filter to just the issues, pull requests, discussions, or releases you care about.
- **See state at a glance.** Icons show whether each issue or pull request is open, closed, merged, or a draft, along with why you were notified and who was involved.
- **Mark as read.** Mark a single item or a whole group as read right from the menu.
- **Private by design.** Tokens are kept in your keychain and only sent to the service they belong to.

## Installation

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

| Service                       | Status    |
| ----------------------------- | --------- |
| GitHub                        | Supported |
| GitHub Enterprise Server      | Supported |
| GitLab™                       | Supported |
| Gitea                         | Planned   |
| Forgejo, including [Codeberg] | Planned   |
| [Tangled]                     | Planned   |

GITLAB is a trademark of GitLab Inc. in the United States and other countries and regions.

### GitHub

Sign in with your browser, entering a one-time code on GitHub to authorize Forge Inbox, or paste a [classic personal access token][github-classic-token] with the `notifications` scope. GitHub's notifications API doesn't accept fine-grained tokens.

If an organization restricts OAuth app access, notifications from its private repositories won't appear until an organization owner [approves Forge Inbox][github-approve-oauth-app]. You can [request approval][github-request-approval] when you authorize the app.

### GitHub Enterprise Server

Forge Inbox's OAuth app is registered on github.com, and OAuth apps only work on the instance they're registered on. To add a GitHub Enterprise Server account, choose **GitHub Enterprise Server**, enter your server's host name, and sign in with a classic personal access token with the `notifications` scope.

### GitLab

Forge Inbox shows your GitLab [to-dos][gitlab-todos]: mentions, assignments, review requests and similar items aimed at you. GitLab has no notifications API like GitHub's, so other activity on issues and merge requests you follow doesn't appear. Marking an item read marks its to-do done.

Add a GitLab.com or self-managed account with a [personal access token][gitlab-pat]. Give it the `api` scope to mark to-dos done from Forge Inbox, or `read_api` to only see them. For a self-managed instance, choose **Self-managed** and enter your server's address, including any path it's served under.

## License

Licensed under the [MIT](LICENSE.txt) license.

[github-approve-oauth-app]: https://docs.github.com/organizations/managing-oauth-access-to-your-organizations-data/approving-oauth-apps-for-your-organization
[github-classic-token]: https://docs.github.com/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens#creating-a-personal-access-token-classic
[Codeberg]: https://codeberg.org
[latest-release]: https://github.com/heaths/forgeinbox/releases/latest
[gitlab-pat]: https://docs.gitlab.com/user/profile/personal_access_tokens/
[gitlab-todos]: https://docs.gitlab.com/user/todos/
[github-request-approval]: https://docs.github.com/account-and-profile/setting-up-and-managing-your-personal-account-on-github/managing-your-membership-in-organizations/requesting-organization-approval-for-oauth-apps
[Tangled]: https://tangled.org
