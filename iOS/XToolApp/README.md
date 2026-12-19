# xtool for iPhone (v1)

A SwiftUI app for working on your projects from an iPhone: three tabs (Projects, Build,
Settings) and the iOS 26 search tab. Designs: the "xtool iOS app mockups" canvas.

## What v1 does

- **GitHub sign-in** with GitHub's device flow (type a code on github.com). No secret ships in the
  app; tokens live in the Keychain and renew by themselves when the GitHub app uses expiring
  tokens. A fine-grained personal access token works too.
- **Projects**: pick repos from your GitHub, or add any GitHub repo by pasting a link (public
  repos need no account). Per project: branch switcher, files, history, pull requests, issues
  (and new issues), Actions runs and releases (IPA downloads).
- **Edit and commit**: edit a text file, commit it to the branch or to a new branch, and open a
  pull request, all through GitHub's API.
- **Build**: builds on this iPhone through an in-app engine (SwiftBuild plus the Swift/Clang
  compiler, run in-process). v1 has the Build tab, steps and log ready, but the engine isn't
  linked yet, so Build & Run says so. **Parity** (compare with an Xcode build) is a placeholder.
- **Search**: your projects, code in them (signed in) and repos on GitHub.

Not in v1: the compiler engine itself, device console, Apple ID signing,
local git clones. Those rows show "Later" in Settings.

## GitHub app (one-time)

1. Create a GitHub app at <https://github.com/settings/apps/new>: any name and homepage, no
   webhook, tick **Enable Device Flow**, keep **Expire user authorization tokens** on.
2. Permissions (repository): Contents, Pull requests, Issues, Actions: read and write;
   Metadata: read. Install it on the repos you want.
3. Paste its **client ID** in the app under Settings › GitHub, or put it in `Info.plist`
   under `XToolGitHubClientID` before building.

## Building

- With xtool: `xtool dev` in this folder.
- With Xcode 26.3: `xcodegen` here, then open `XToolApp.xcodeproj`.
