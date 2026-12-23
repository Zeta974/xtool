#pragma once

#include "llvm/ADT/ArrayRef.h"

namespace xtool {

/// Apple's `libtool -static`, by LLVM.
int runLibtool(llvm::ArrayRef<const char *> args);

} // namespace xtool
