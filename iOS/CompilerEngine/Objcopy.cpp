#include "Tools.h"

#include "llvm-objcopy.cpp"

int xtool::runObjcopy(llvm::ArrayRef<const char *> args) {
  llvm::SmallVector<char *, 64> argv;
  for (const char *arg : args) argv.push_back(const_cast<char *>(arg));
  return llvm_objcopy_main(argv.size(), argv.data(), {args[0], nullptr, false});
}
