#pragma once

#include "llvm/ADT/ArrayRef.h"

namespace xtool {

/// Apple's `libtool -static`, by LLVM.
int runLibtool(llvm::ArrayRef<const char *> args);

/// Apple's `strip` and `bitcode_strip`, by LLVM.
int runObjcopy(llvm::ArrayRef<const char *> args);

} // namespace xtool
