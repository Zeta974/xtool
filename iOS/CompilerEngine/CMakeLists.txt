# Built as an external project of LLVM, after Swift, so that CMake knows every library that the
# compilers need. The idea is from hazerbvisor/xtool-ipadOS-port (MIT).

set(XTOOL_SWIFT_VERSION "" CACHE STRING "The Swift release these sources are from")

set(clang_driver "${LLVM_MAIN_SRC_DIR}/../clang/tools/driver")
set(libtool "${LLVM_MAIN_SRC_DIR}/tools/llvm-libtool-darwin")
set(objcopy "${LLVM_MAIN_SRC_DIR}/tools/llvm-objcopy")
set(scanner "${LLVM_EXTERNAL_SWIFT_SOURCE_DIR}/lib/Tooling/libSwiftScan")

add_library(XToolCompiler SHARED
  XToolCompiler.cpp
  Libtool.cpp
  Objcopy.cpp
  LeftOut.cpp
  "${clang_driver}/cc1_main.cpp"
  "${clang_driver}/cc1as_main.cpp"
  "${objcopy}/ObjcopyOptions.cpp"
  # What Swift's driver, a part of SwiftBuild, loads to find the modules that a target needs
  "${scanner}/libSwiftScan.cpp"
  "${scanner}/SwiftCaching.cpp"
)
add_dependencies(XToolCompiler
  intrinsics_gen
  LibtoolDarwinOptsTableGen
  ObjcopyOptsTableGen
  InstallNameToolOptsTableGen
  BitcodeStripOptsTableGen
  StripOptsTableGen
  clang-tablegen-targets
  clang-resource-headers
)
# Newer LLVMs have one target for these.
foreach(generated ARMTargetParserTableGen AArch64TargetParserTableGen target_parser_gen)
  if(TARGET ${generated})
    add_dependencies(XToolCompiler ${generated})
  endif()
endforeach()
llvm_update_compile_flags(XToolCompiler)

target_include_directories(XToolCompiler PRIVATE
  include
  "${libtool}"
  "${LLVM_BINARY_DIR}/tools/llvm-libtool-darwin"
  "${objcopy}"
  "${LLVM_BINARY_DIR}/tools/llvm-objcopy"
  "${LLVM_EXTERNAL_SWIFT_SOURCE_DIR}/include"
  "${LLVM_BINARY_DIR}/tools/swift/include"
  "${LLVM_EXTERNAL_SWIFT_SOURCE_DIR}/stdlib/public/SwiftShims"
  "${LLVM_MAIN_SRC_DIR}/../clang/include"
  "${LLVM_BINARY_DIR}/tools/clang/include"
  "${LLVM_MAIN_SRC_DIR}/../lld/include"
)
target_compile_definitions(XToolCompiler PRIVATE XTOOL_SWIFT_VERSION="${XTOOL_SWIFT_VERSION}")

llvm_map_components_to_libnames(llvm_libraries
  ${LLVM_TARGETS_TO_BUILD}
  Analysis BinaryFormat CAS CodeGen Core IPO MC MCParser ObjCARCOpts ObjCopy Object Option Passes Support
  TargetParser TextAPI
)
target_link_libraries(XToolCompiler PRIVATE
  swiftDependencyScan
  swiftDriver
  swiftFrontendTool
  swiftCompilerModules
  clangBasic
  clangCAS
  clangCodeGen
  clangDriver
  clangFrontend
  clangFrontendTool
  clangSerialization
  lldCommon
  lldMachO
  ${llvm_libraries}
)

# The Swift parts of the compiler use iOS's own Swift runtime, and Xcode's static C++ overlay.
get_filename_component(swift_bin "${CMAKE_Swift_COMPILER}" DIRECTORY)
target_link_directories(XToolCompiler PRIVATE
  "${CMAKE_OSX_SYSROOT}/usr/lib/swift"
  "${swift_bin}/../lib/swift/iphoneos"
  "${CMAKE_BINARY_DIR}/lib/swift/host/compiler"
)
target_link_libraries(XToolCompiler PRIVATE objc swiftCore)
target_link_options(XToolCompiler PRIVATE
  "LINKER:-dead_strip"
  "LINKER:-exported_symbols_list,${CMAKE_CURRENT_SOURCE_DIR}/exports.txt"
)
set_target_properties(XToolCompiler PROPERTIES
  # Not swiftc, which CMake would pick because of the Swift libraries.
  LINKER_LANGUAGE CXX
  LINK_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/exports.txt"
  BUILD_WITH_INSTALL_NAME_DIR ON
  INSTALL_NAME_DIR "@rpath/XToolCompiler.framework"
  PREFIX ""
  SUFFIX ""
  LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/xtool"
)
