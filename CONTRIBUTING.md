# Contributing

This is a fork of [xtool](https://github.com/xtool-org/xtool) that adds Android, Xcode projects and an iPhone app.

## Bug reports and feature requests

- Something here (Android, Xcode projects, the iPhone app): create a [new issue](https://github.com/Zeta974/xtool/issues/new/choose). If the app differs from Xcode's build, say which file or setting differs and which Xcode version you compared with.
- Something that also happens with upstream xtool on Linux, Windows or macOS: please [report it there](https://github.com/xtool-org/xtool/issues/new/choose).

## Branches and builds

- `main` holds everything that is finished. Start your branch from it, and open pull requests against it.
- Every push to `main` is built for Android and published as [`android-latest`](https://github.com/Zeta974/xtool/releases/tag/android-latest), which `xtool-update` installs.
- Branches named `claude/…` or `android/…` get a test build too: `xtool-update --pr <number>` or `xtool-update --branch <name>`. Plain `xtool-update` goes back to `main`.

## Code and documentation

External contributions are very welcome. Take a look at [/Documentation/Contributing/README.md](/Documentation/Contributing/README.md) for details regarding the development process.

## AI tool usage

You may use AI tools to assist your contributions. You are fully responsible
for everything you submit.

- **Understand it**: You must be able to explain every line of your code.
- **Disclose it**: Pick an AI assistance level (0/1/2) in the PR template.
- **Own it**: You are the author. If a reviewer asks "why?", you answer - not the AI. [Don't be a meat proxy.](https://dontbeameatproxy.com)
