#include "Tools.h"

// llvm-libtool-darwin keeps its options in static variables, which only this file can reset.
#include "llvm-libtool-darwin.cpp"

int xtool::runLibtool(llvm::ArrayRef<const char *> args) {
  OutputFile.clear();
  InputFiles.clear();
  ArchType.reset();
  LibraryOperation = Operation::None;
  DeterministicOption = false;
  NonDeterministicOption = false;
  FileList.clear();
  Libraries.clear();
  LibrarySearchDirs.clear();
  DependencyInfoPath.clear();
  VersionOption = false;
  NoWarningForNoSymbols = false;
  WarningsAsErrors = false;
  IgnoredSyslibRoot.clear();
  GlobalDependencyInfo.reset();

  llvm::SmallVector<char *, 64> argv;
  for (const char *arg : args) argv.push_back(const_cast<char *>(arg));
  return llvm_libtool_darwin_main(argv.size(), argv.data(), {args[0], nullptr, false});
}
