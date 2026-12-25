# Control your app's structure

Add resources, modify your `Info.plist`, and more. 

## Overview

When building your app, xtool provides many knobs to add resources and modify files in its `.app` bundle. This article explains how to perform some common tasks along these lines.

Many of the tasks here involve modifying the `xtool.yml` file. The default `xtool new` template should generate this file for you. If you don't have it, make sure you create one first.

```bash
cat > xtool.yml << EOF
version: 1
bundleID: com.example.Hello
EOF
```

## Change your bundle ID

You can update your app's bundle ID by editing the `bundleID` field in `xtool.yml`.

> Note:
>
> xtool adds a prefix to your bundle ID when signing and installing the app on a real device. For example, it may update the above bundle id to `XTL-1234.com.example.Hello`. This is because, at least with free accounts (those not enrolled in the Apple Developer Program), two accounts cannot use the same bundle ID. Prefixing ensures that if you share your app with someone else, they won't run into a bundle ID conflict when installing it.
>
> With additional engineering effort, this limitation could be lifted for paid Developer Program users by leveraging wildcard provisioning profiles. If you have a concrete use case for this and/or wish to contribute, please [file an issue](https://github.com/xtool-org/xtool/issues/new).

## Customize Info.plist

xtool automatically generates a bare-bones `Info.plist` file for you. However, you may need to add new `Info.plist` keys or edit existing ones.

To do this, create an `Info.plist` file in your project containing just the keys you want to add/update, and tell xtool about it by adding the `infoPath` key:

```yaml
infoPath: path/to/Info.plist
```

> Tip:
>
> After running `xtool dev [build]`, you can inspect the built app bundle at `./xtool/YourApp.app` to view its `Info.plist` and other resources. 

For example, you might create an `Info.plist` file that looks something like

```plist
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>UISupportedInterfaceOrientations</key>
    <array>
        <string>UIInterfaceOrientationLandscapeLeft</string>
        <string>UIInterfaceOrientationLandscapeRight</string>
    </array>
    <key>CFBundleDisplayName</key>
    <string>My App</string>
</dict>
</plist>
```

- The default `Info.plist` has a `UISupportedInterfaceOrientations` value of portrait. This will replace it with landscape-only.
- We don't include a `CFBundleDisplayName` by default, so this will add the key and specify a display name of "My App".

## Copy resources (SwiftPM)

If you need to include non-code resource files, like images, the easiest way to do so is to use [SwiftPM Resources](https://developer.apple.com/documentation/xcode/bundling-resources-with-a-swift-package). These "just work" with xtool.

For example, if you have `Sources/Hello/Blob.png`, you can include it in your app by updating the `targets` in your `Package.swift` to

```swift
targets: [
    .target(
        name: "Hello",
        resources: [.copy("Blob.png")]
    ),
]
```

Then, to draw it on screen, you can use

```swift
Image("Blob", bundle: Bundle.module)
```

## Copy resources (top level)

SwiftPM resources are copied into `.bundle` directories nested inside your `.app`. Sometimes, you need to place a file in a specific location in the app directory instead.

To achieve this, you can include a `resources` array in your `xtool.yml` containing a list of files that should be directly included at the root level of the app bundle.

For example, if you use Firebase, you usually need to include a [`GoogleServices-Info.plist`](https://firebase.google.com/docs/ios/setup#add-config-file) file in your root bundle. If you saved this file in your project directory at `./Resources/GoogleServices-Info.plist`, you can update your `xtool.yml` with

```yaml
resources:
- Resources/GoogleServices-Info.plist
```

The file will be copied to `Hello.app/GoogleServices-Info.plist`.

## Asset catalogs and string catalogs

xtool compiles Xcode asset catalogs (`.xcassets`) and string catalogs (`.xcstrings`) on every platform, without Xcode:

- An asset catalog becomes an `Assets.car`, so `Image("name")`, `UIImage(named:)`, `Color("name")` and folders with "Provides Namespace" (`Image("Folder/name")`) work as in Xcode. Image sets (PNG, JPEG, SVG; 1x/2x/3x; light/dark; sRGB/Display P3), color sets and the app icon set are supported. An `AccentColor` color set becomes the app's accent color, and a `WidgetBackground` color set becomes a widget's background.
- A string catalog becomes `<language>.lproj/<Table>.strings` (and `.stringsdict` for plural and device variations), so `Text("key")`, `String(localized:)` and `NSLocalizedString` are translated. `InfoPlist.xcstrings` translates `Info.plist` keys such as permission prompts.

To put catalogs in the app itself, as an Xcode app target does, list them in `resources`:

```yaml
resources:
- Resources/Assets.xcassets
- Resources/Localizable.xcstrings
- Resources/InfoPlist.xcstrings
```

Catalogs declared as SwiftPM resources (e.g. `resources: [.process("Resources")]`) are compiled into that target's resource bundle, for use with `bundle: .module`. Catalogs of the app product's own targets are also compiled into the app itself, so code written for Xcode works without `bundle: .module`.

If the asset catalog has an app icon set (`AppIcon`, or the only one) and `iconPath` isn't set, it becomes the app icon.

> Note:
>
> PDF images need the `pdftocairo` command (from poppler). HEIC images need `dec265` (from libde265) to look the same to old devices as with Xcode; without it, they still work. A few asset types, such as sprite atlases, aren't supported yet. xtool skips what it can't compile with a warning instead of failing the build.

## Add an app icon

Say your app icon is saved at `Resources/AppIcon.png`. You can make this your app icon by setting the `iconPath` key in `xtool.yml`:

```yaml
iconPath: Resources/AppIcon.png
```

> Tip:
>
> Your app icon must be a png, and it should ideally have a resolution of 1024x1024px.

## Add entitlements

You may need to add special [entitlements](https://developer.apple.com/documentation/bundleresources/entitlements) to your app, for example you need the `com.apple.developer.homekit` entitlement in order to connect to HomeKit devices.

First create an `App.entitlements` file with the necessary entitlements:

```plist
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.developer.homekit</key>
    <true/>
</dict>
</plist>
```

Then, tell xtool about it via `xtool.yml`:

```yaml
entitlementsPath: App.entitlements
```

Or let xtool do both, like the Signing & Capabilities tab in Xcode:

```sh
xtool dev capabilities add homekit
```

`xtool dev capabilities` lists the app's capabilities and the ones you can add, and marks the ones a free team can't sign with.

## Choose the signing team

xtool signs with the team you picked at login. To sign this app with another team every time, set its team ID in `xtool.yml`:

```yaml
teamID: ABCDE12345
```

`--team <ID or name>` overrides it for one command, and `xtool auth team` changes your default team.

> Troubleshooting:
>
> There are a number of situations in which xtool may not be able to successfully apply an entitlement to your app.
>
> - Some entitlements, such as [Network Extension](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.networkextension), don't work with free developer accounts. You might need to enrol in one of the Apple Developer Programs to use these.
> - Other entitlements, like [User Notifications Filtering](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.usernotifications.filtering), require special permission from Apple. If you do have the appropriate permission, these may or may not work with xtool.
> - Many entitlements require specific "Capabilities" to be enabled on your app in the Developer Services portal. xtool handles this for you, but we need to add code to xtool for each Entitlement-Capability mapping. If you run into a Capability that we don't handle yet, please let us know.
>
> Entitlements are a large surface area. If you find any bugs or missing functionality, please [create a GitHub Issue](https://github.com/xtool-org/xtool/issues/new/choose).
