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
- **Build**: builds on this iPhone. The app gets the project from GitHub, builds it with SwiftBuild
  and the Swift and Clang compilers inside the app, then signs and installs it. It needs the iOS
  SDK first: see "Building on the iPhone" below. **Parity** compares two
  builds file by file, like `compare-app.py` in xtool-android-port. The Xcode build can be a file, come
  from the releases of any repo, or be made by GitHub Actions with "Build this commit with Xcode". That
  adds `.github/workflows/xtool-xcode-build.yml` to the repo you pick, and keeps each build as a
  pre-release named `xcode-ref-<project>-<commit>-<configuration>-xcode<version>`. In private repos
  GitHub charges for the Mac's minutes.
- **Install** an `.ipa` on another iPhone over Wi-Fi, or on this one (iOS 27, below): from Files, the share sheet or a GitHub
  release. The app signs it with one of your Apple IDs (sign-in with two-factor code, team picker) and
  installs it like `xtool install`, with XKit.
- **Shared certificate**: a free team can only have one tool's certificate, so the app and xtool
  elsewhere revoke each other's unless they share it. Run `xtool ds certificates export <file>`
  there, then pick the file in Settings › Signing and profiles. A `.p12` development certificate works too.
- **Local anisette**: the Mac-style device token that Apple's sign-in wants is made in the app
  (`Vendor/AppleADI`), with no server. Settings › Apple ID › Device token can use your own
  `xtool-adi serve --host 0.0.0.0` instead (by address, or found on the Wi-Fi), or public servers.
- **Debug**: a paired device's live console, its crash logs, and the last build's log.
- **Settings**: Apple IDs and their teams, paired devices, and the team's certificates, app IDs, devices
  and profiles.
- **Search**: your projects, code in them (signed in) and repos on GitHub.

Not in v1: local git clones.
Those rows show "Later" in Settings.

## Signing without an Apple ID

In Settings › Signing accounts, tap **Add a certificate and profile** and pick a `.p12` certificate
together with the `.mobileprovision` files made for it. The app takes the profile's bundle ID if the
profile doesn't cover its own, and loses entitlements that the profile doesn't have. In a terminal:
`xtool install App.ipa --certificate cert.p12 --profile App.mobileprovision`.

## Look

Icons are GitHub's Octicons in their bold version, colors are GitHub's own (`Look/Primer.swift`, from
@primer/primitives) and languages have their GitHub colors. Xcode's icon is loaded from the App Store.
`Scripts/github-look.py` makes `Octicons.swift` and `LanguageColors.swift`; add an icon's name there to
use another one. Filters and views are chosen with the buttons in `Look/Chips.swift`, which scroll
sideways, instead of segmented controls.

## Certificate and pairing file at the first start

`xtool dev` gives this app the certificate it signed it with and the pairing file of the iPhone, so that
both sign with one certificate and the app can reach its own iPhone right away. The app takes them over
when it opens and deletes the file (`Documents/xtool-setup.plist`). For an .ipa:
`xtool install --give-certificate --give-pairing-file xtool.ipa`.

`--give-pairing-file`, or "Give it the pairing file" when installing with this app, also works for other
apps: SideStore, LiveContainer, StikTest and ByeTunes get it where they look for it, all others as
`Documents/pairingFile.plist` (Feather, StikDebug...). Only use it for apps you trust.

## A new version of xtool, installed by xtool

Settings › Update gets xtool's newest code from GitHub, builds it on the iPhone and installs it over the running
version. It needs an SDK, this iPhone among the devices, and an account to sign with. "Build an .ipa" stops before
signing and gives you the file. The first build takes longest and downloads several hundred MB. Only versions
built this way know their commit; it's `XToolCommit` in their Info.plist.

You can also open xtool's own .ipa in the app and install it on this iPhone, signed by the same team as the one that runs.
iOS ends xtool while it does that; a notification says when to open the new one. Projects, accounts and
SDKs stay. If the new version doesn't start, install one from another device with `xtool dev`.

## Refreshing installed apps

Apps signed with a free account stop opening after 7 days, because their provisioning profile expires.
Settings › Installed apps lists when, and gives an app (xtool itself too) a new profile without installing
it again: iOS takes any profile on the device that allows the app and its certificate. xtool also does it by
itself when less than 3 days are left, when it's opened or when iOS wakes it up while the iPhone charges, if
it can reach the iPhone without help. A day before an app expires there's a notification. An app has to be
installed again if its certificate was revoked. In a terminal: `xtool refresh`, or `xtool refresh --list`.

## Building on the iPhone

1. In Settings › SDK, download Xcode with your Apple ID. The app keeps only the iPhone parts. SDKs newer
   than Xcode 26.3's need a second compiler, which the app downloads for the first build.
2. Open a project, tap Build & Run. If the repo has several projects, pick one.
   `iOS/BuildEngine/test/Hello` in xtool's own repo is a small one to try.

Projects with Metal shaders need Apple's Metal compiler, as with Xcode. The app downloads the one that
belongs to the SDK's Xcode from Apple for the first such build, about 700 MB, and keeps 140 MB of it
(`iOS/MetalEngine`). `iOS/BuildEngine/test/MetalCheck` is a project to try it with.

Not possible yet: Swift packages with macros or build plugins, run scripts, and dSYMs.

## Adding a device

**iOS 27 and later, without a cable**: in Settings › Devices, tap **Pair without a cable**. On the
device to pair, open Settings › Privacy & Security › Developer Mode, tap **xtool** and enter its passcode and type the code
the app shows. Both devices must be on the same Wi-Fi.

**This iPhone itself** (iOS 27) pairs the same way:

1. Open Settings › Privacy & Security › Developer Mode and leave it open.
2. In xtool, tap **Pair without a cable**, and switch back to Settings within 30 seconds.
3. Tap **xtool**, and type the code from the notification.
4. Install LocalDevVPN, from the [App Store](https://apps.apple.com/app/id6755608044) (only if you had
   it before December 2026) or its [project page](https://github.com/jkcoxson/LocalDevVPN). iOS
   doesn't let apps connect to its services directly, so xtool turns this VPN on when you install on
   this iPhone or read its logs.

Changing the device's passcode can undo the pairing; pair it again then.

**iOS 26 and earlier** only pair over USB, once, with a computer or an Android phone:
`xtool wifi pair -o iphone.plist`. Send the file to the iPhone that runs this app and pick it in
Settings › Devices. The target must be unlocked and on the same Wi-Fi. If it isn't found, enter its
IP address on the device's page.

### Without Wi-Fi

iOS refuses new connections from an iPhone to itself through a VPN while mobile data is on and there's
no Wi-Fi. There are two ways around that, also in Settings › Devices › Install without Wi-Fi:

- **Mobile data off for a moment.** xtool asks you to turn it off, connects, and asks you to turn it back
  on; downloading, signing and installing go on over mobile data. A shortcut you add once can do the
  switching. xtool only uses it once "Check it" has worked.
- **Personal Hotspot, without a VPN.** Turn it on (nobody has to join) and install. This needs a pairing
  file made over USB, e.g. by `xtool wifi pair`, added in Settings › Devices. With one, xtool doesn't need
  the VPN on Wi-Fi either.

## GitHub app (one-time)

1. Create a GitHub app at <https://github.com/settings/apps/new>: any name and homepage, no
   webhook, tick **Enable Device Flow**, keep **Expire user authorization tokens** on.
2. Permissions (repository): Contents, Pull requests, Issues, Actions: read and write;
   Metadata: read. For Xcode builds from the Parity page also Workflows: read and write (without it
   you paste the workflow on GitHub yourself). Install it on the repos you want.
3. Paste its **client ID** in the app under Settings › GitHub, or put it in `Info.plist`
   under `XToolGitHubClientID` before building.

## Building

- With xtool: `xtool dev` in this folder.
  It uses the iPhone parts of xtool through `../XToolKit`.
- With Xcode 26.3: `xcodegen` here, then open `XToolApp.xcodeproj`. Xcode 26 can't link XKit's
  signing library, so this build can't sign, install or read device logs.
