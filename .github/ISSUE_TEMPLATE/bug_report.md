---
name: Bug report
about: Report a bug
title: ''
labels: bug
assignees: ''

---

## Description

A clear and concise description of what the bug is.

## Environment

Please provide as much of the following information as is relevant.

xtool version:
<!-- xtool --version; on Android also paste the output of: xtool doctor -->

Host OS (Android/iOS/macOS/Linux/WSL):

Host OS version:
<!-- Android: Settings > About phone, and the device model -->
<!-- macOS: Apple Logo > About this Mac -->
<!-- Linux: -->
<!--   cat /etc/*-release -->
<!-- Windows: -->
<!--   Get-WinVer; wsl -l -v -->

iOS device version:
<!-- Settings > General > About > iOS Version -->

Swift version:
<!-- swift --version -->

SDK version:
<!-- macOS: -->
<!--   xcodebuild -version; xcrun -sdk iphoneos -show-sdk-version -->
<!-- Linux/WSL: -->
<!--   swift sdk configure darwin arm64-apple-ios --show-configuration | grep -o 'iPhoneOS[0-9.]*\.sdk$' -->
