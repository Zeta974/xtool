#include "swift/DriverTool/DriverTool.h"
#include "swift/Immediate/Immediate.h"

// Parts of the compiler that the ones in this library mention, but an app can't use.

namespace swift {

// Running scripts needs a JIT, which iOS doesn't allow. Leaving it out saves its whole library.
int RunImmediately(CompilerInstance &, const ProcessCmdLine &, const IRGenOptions &,
                   const SILOptions &, std::unique_ptr<SILModule> &&) {
  return 1;
}

int RunImmediatelyFromAST(CompilerInstance &) { return 1; }

// The module scanner can also run the compiler as a whole. xtool_compiler_run does that here.
int mainEntry(int, const char **) { return 1; }

} // namespace swift
