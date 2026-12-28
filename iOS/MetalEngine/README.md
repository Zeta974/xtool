# Metal engine

Runs Apple's own Metal compiler inside the iPhone app, so shaders get the same code as with Xcode.
It doesn't contain the compiler: the app downloads that from Apple, as Xcode does.

Apple's compiler is a Mac program, but it has code for Apple's processors and only uses parts of the
system that iOS has too. So:

1. `Sources/XcodeSDK/Metal` finds the download that belongs to an Xcode, and takes the compiler (`metal`),
   the linker (`air-lld`) and Metal's headers out of its disk image.
2. `DeviceProgram.swift` there changes the header of both programs: they become plug-ins for iOS, which
   use XMetal instead of `libSystem`.
3. The app signs them with its own certificate. iOS only loads code signed like the app.
4. [XMetal](include/XMetal.h) loads a program and calls its `main`. It has everything of `libSystem`, except
   that `exit` only ends the run, that starting a program runs it in the same process, and that the cache
   folder is the app's.

The *Metal engine* workflow publishes the library as release `metal-engine-<version>`. To change it, raise
`version` in `version.env` and push; then put the new URL and the checksum from the release's notes in
`iOS/XToolKit/Package.swift`.

`test/run.sh` does all of this on an Intel Mac with Apple's real download, except for signing with a
certificate, and compares the compiled shaders with Xcode's.
