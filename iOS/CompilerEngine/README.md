# Compiler engine

Swift, Clang, LLD and libtool as one library for the iPhone app. iOS doesn't let apps start other
programs, so the app calls the compiler instead: see
[XToolCompiler.h](include/XToolCompiler.h).

- `versions.env`: this library's version, and the Swift release it's built from. That should be the
  Swift of the Xcode that xtool's output is compared with, currently 26.3. `versions-6.4.env` is a
  second compiler for the SDKs of Xcode 27, which the app downloads together with such an SDK.
- `CMakeLists.txt` is an external project in LLVM's build, next to Swift, so that CMake knows every
  library the compilers need. `patches` leaves out what an app can't use, like the JIT.
  They also make LLD's files more like those of Apple's linker: names stored once, string sections
  such as `__oslogstring` kept apart, no padding after `__unwind_info`.
  They also let copies of the library work at the same time: each prints to its own output instead
  of the app's stdout, and passes on the crashes of others. The builder loads up to four copies
  (`Sources/XToolBuild/CompilerPool.swift`).
- `Macros`: Xcode's macros, such as `@Observable`, and the server that runs them in the compiler's
  process. Packages with macros of their own can't be built on an iPhone: a macro is a program too.
- `test/run.sh` compiles a small app with the library in the iPhone simulator.

The *Compiler engine* workflow builds it, which takes hours, and publishes new versions as release
`compiler-engine-<version>`. To change it, raise `version` in `versions.env` and push; then put the
new URLs and checksums from the release's notes in `iOS/XToolKit/Package.swift`.

`./build.sh` does the same on a Mac with Xcode, CMake and Ninja.

Building all of this as a library started from
[xtool-ipadOS-port](https://github.com/hazerbvisor/xtool-ipadOS-port) (MIT), which first showed
that it works.

`Macros/Sources/ObservationMacros` and `SwiftMacros` are copies from the Swift compiler
(Apache 2.0 with Runtime Library Exception); the other macros come from
[OpenAppleMacros](https://github.com/xtool-org/OpenAppleMacros) (MIT), not from Apple.
