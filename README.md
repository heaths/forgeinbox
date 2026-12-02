# Forge Inbox

Forge Inbox is a macOS menu bar app that brings your notifications from code forges like GitHub into one inbox. It checks each of your accounts in the background, marks the menu bar icon when something new arrives, and lets you open or mark items as read without leaving what you're doing.

<img src="https://raw.githubusercontent.com/heaths/forgeinbox/main/Design/screenshot.png" alt="Forge Inbox showing GitHub issues and pull requests grouped by repository" width="526">

- **One inbox for every account.** Add as many accounts as you like and see their notifications together.
- **Group and filter.** Group by repository, account, or type, and filter to just the issues, pull requests, discussions, or releases you care about.
- **See state at a glance.** Icons show whether each issue or pull request is open, closed, merged, or a draft, along with why you were notified and who was involved.
- **Mark as read.** Mark a single item or a whole group as read right from the menu.
- **Private by design.** Tokens are kept in your keychain and only sent to the service they belong to.

## Installation

An installation package is coming soon. Until then, you can build the app from source with Xcode.

## Supported services

| Service                       | Status    |
| ----------------------------- | --------- |
| GitHub                        | Supported |
| GitHub Enterprise Server      | Supported |
| GitLab™                       | Planned   |
| Gitea                         | Planned   |
| Forgejo, including [Codeberg] | Planned   |
| [Tangled]                     | Planned   |

GitLab is a trademark of GitLab Inc.

### GitHub

Sign in with your browser, entering a one-time code on GitHub to authorize Forge Inbox, or paste a [classic personal access token][github-classic-token] with the `notifications` scope. GitHub's notifications API doesn't accept fine-grained tokens.

If an organization restricts OAuth app access, notifications from its private repositories won't appear until an organization owner [approves Forge Inbox][github-approve-oauth-app]. You can [request approval][github-request-approval] when you authorize the app.

### GitHub Enterprise Server

Forge Inbox's OAuth app is registered on github.com, and OAuth apps only work on the instance they're registered on. To add a GitHub Enterprise Server account, choose **GitHub Enterprise Server**, enter your server's host name, and sign in with a classic personal access token with the `notifications` scope.

## License

Licensed under the [MIT](LICENSE.txt) license.

[github-approve-oauth-app]: https://docs.github.com/organizations/managing-oauth-access-to-your-organizations-data/approving-oauth-apps-for-your-organization
[github-classic-token]: https://docs.github.com/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens#creating-a-personal-access-token-classic
[Codeberg]: https://codeberg.org
[github-request-approval]: https://docs.github.com/account-and-profile/setting-up-and-managing-your-personal-account-on-github/managing-your-membership-in-organizations/requesting-organization-approval-for-oauth-apps
[Tangled]: https://tangled.org
