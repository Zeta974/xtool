#include "swift/Immediate/Immediate.h"

// Running scripts needs a JIT, which iOS doesn't allow. Leaving it out saves its whole library.

namespace swift {

int RunImmediately(CompilerInstance &, const ProcessCmdLine &, const IRGenOptions &,
                   const SILOptions &, std::unique_ptr<SILModule> &&) {
  return 1;
}

int RunImmediatelyFromAST(CompilerInstance &) { return 1; }

} // namespace swift
