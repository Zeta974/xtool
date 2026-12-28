// The Swift and Clang compilers and LLD, callable from inside an app.

#include "XToolCompiler.h"
#include "Tools.h"

#include "clang/Basic/DiagnosticIDs.h"
#include "clang/Basic/DiagnosticOptions.h"
#include "clang/Driver/Compilation.h"
#include "clang/Driver/Driver.h"
#include "clang/Driver/Job.h"
#include "clang/Driver/Options.h"
#include "clang/Driver/ToolChain.h"
#include "clang/Frontend/CompilerInvocation.h"
#include "clang/Frontend/TextDiagnosticPrinter.h"
#include "lld/Common/Driver.h"
#include "swift/Basic/InitializeSwiftModules.h"
#include "swift/FrontendTool/FrontendTool.h"
#include "swift/SIL/SILBridging.h"
#include "llvm/ADT/SmallString.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/Config/llvm-config.h"
#include "llvm/Support/Allocator.h"
#include "llvm/Support/CommandLine.h"
#include "llvm/Support/CrashRecoveryContext.h"
#include "llvm/Support/ErrorHandling.h"
#include "llvm/Support/FileSystem.h"
#include "llvm/Support/Path.h"
#include "llvm/Support/StringSaver.h"
#include "llvm/Support/TargetSelect.h"
#include "llvm/Support/VirtualFileSystem.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/TargetParser/Host.h"

#include <atomic>
#include <fcntl.h>
#include <mutex>
#include <string>
#include <unistd.h>

LLD_HAS_DRIVER(macho)

using namespace llvm;

// From patches/llvm-project-*.patch
namespace llvm {
int xtoolOutput(bool IsError);
}

// In clang's own driver sources
int cc1_main(ArrayRef<const char *> Argv, const char *Argv0, void *MainAddr);
int cc1as_main(ArrayRef<const char *> Argv, const char *Argv0, void *MainAddr);

namespace {

using Arguments = SmallVector<const char *, 256>;

// Deep SwiftUI expressions need far more than the 512 KB that iOS gives threads.
constexpr unsigned stackSize = 64 << 20;

std::atomic<bool> canLink{true};

void *mainAddress() { return reinterpret_cast<void *>(&xtool_compiler_run); }

int runLinker(ArrayRef<const char *> args) {
  if (!canLink) {
    errs() << "error: the linker crashed earlier. Restart xtool to link again.\n";
    return 1;
  }
  Arguments linkerArgs(args.begin(), args.end());
  linkerArgs[0] = "ld64.lld";
  const lld::DriverDef drivers[] = {{lld::Darwin, &lld::macho::link}};
  lld::Result result = lld::lldMain(linkerArgs, outs(), errs(), drivers);
  if (!result.canRunAgain) canLink = false;
  return result.retCode;
}

/// Adds the toolchain's resource folder. The tools would look for it next to the app's executable.
void addResourceDirectory(Arguments &args, const char *tool, StringRef name, std::string &path) {
  if (is_contained(args, StringRef("-resource-dir"))) return;
  SmallString<256> resources(sys::path::parent_path(sys::path::parent_path(tool)));
  sys::path::append(resources, "lib", "swift", name);
  path = std::string(resources);
  args.push_back("-resource-dir");
  args.push_back(path.c_str());
}

/// Prepares the parts of the compiler that are written in Swift, which works only once per process.
/// `swiftscan_scanner_create` does the same if it's first.
void initializeSwiftOnce() {
  static std::once_flag once;
  std::call_once(once, [] {
    if (!swiftModulesInitialized()) initializeSwiftModules();
  });
}

int runSwiftFrontend(ArrayRef<const char *> args) {
  initializeSwiftOnce();

  BumpPtrAllocator allocator;
  StringSaver saver(allocator);
  Arguments frontendArgs(args.begin() + 1, args.end());
  cl::ExpandResponseFiles(saver, cl::TokenizeGNUCommandLine, frontendArgs);
  if (!frontendArgs.empty() && StringRef(frontendArgs[0]) == "-frontend")
    frontendArgs.erase(frontendArgs.begin());

  std::string resources;
  addResourceDirectory(frontendArgs, args[0], "", resources);
  return swift::performFrontend(frontendArgs, args[0], mainAddress());
}

/// One step of a clang command line, which clang would start as its own process.
int runClangJob(ArrayRef<const char *> args) {
  cl::ResetAllOptionOccurrences();
  StringRef tool = args.size() > 1 ? args[1] : "";
  if (tool == "-cc1") {
    // Clang leaves its memory to the end of the process, which doesn't come here.
    Arguments cc1Args;
    for (const char *arg : args.drop_front())
      if (StringRef(arg) != "-disable-free") cc1Args.push_back(arg);
    return cc1_main(cc1Args, args[0], mainAddress());
  }
  if (tool == "-cc1as") return cc1as_main(args.drop_front(2), args[0], mainAddress());
  StringRef name = sys::path::filename(args[0]);
  if (name == "ld" || name == "ld64.lld") return runLinker(args);
  errs() << "error: clang needs " << name << ", which this device can't run\n";
  return 127;
}

int runClang(ArrayRef<const char *> originalArgs) {
  BumpPtrAllocator allocator;
  Arguments args(originalArgs.begin(), originalArgs.end());
  if (Error error = clang::driver::expandResponseFiles(args, /*ClangCLMode=*/false, allocator)) {
    errs() << "error: " << toString(std::move(error)) << '\n';
    return 1;
  }
  if (args.size() > 1 && StringRef(args[1]).starts_with("-cc1")) return runClangJob(args);

  // Xcode's clang and this one number their folders differently; this link leads to either.
  std::string resources;
  addResourceDirectory(args, args[0], "clang", resources);

#if LLVM_VERSION_MAJOR >= 21
  auto ownedOptions = clang::CreateAndPopulateDiagOpts(args);
  clang::DiagnosticOptions &options = *ownedOptions;
#else
  // The printer and the engine share it, and the last of them deletes it.
  IntrusiveRefCntPtr<clang::DiagnosticOptions> ownedOptions = clang::CreateAndPopulateDiagOpts(args);
  clang::DiagnosticOptions *options = ownedOptions.get();
#endif
  auto *printer = new clang::TextDiagnosticPrinter(errs(), options);
  printer->setPrefix("clang");
  clang::DiagnosticsEngine diagnostics(new clang::DiagnosticIDs(), options, printer);

  clang::driver::Driver driver(args[0], sys::getDefaultTargetTriple(), diagnostics);
  driver.setTargetAndMode(
      clang::driver::ToolChain::getTargetAndModeFromProgramName(args[0]));
  // Without a new enough version Clang leaves out options that LLD needs. The last one counts.
  args.insert(args.begin() + 1, "-mlinker-version=1000");
  if (sys::path::filename(args[0]) == "clang++") args.insert(args.begin() + 1, "--driver-mode=g++");

  std::unique_ptr<clang::driver::Compilation> compilation(driver.BuildCompilation(args));
  if (!compilation || compilation->containsError()) return 1;

  // Handles -### and --version, which have no jobs.
  if (compilation->getJobs().empty() ||
      compilation->getArgs().hasArg(clang::driver::options::OPT__HASH_HASH_HASH)) {
    SmallVector<std::pair<int, const clang::driver::Command *>, 4> failing;
    return driver.ExecuteCompilation(*compilation, failing);
  }

  int status = 0;
  for (const clang::driver::Command &job : compilation->getJobs()) {
    Arguments jobArgs{job.getExecutable()};
    append_range(jobArgs, job.getArguments());
    if ((status = runClangJob(jobArgs)) != 0) break;
  }
  printer->finish();
  if (status) compilation->CleanupFileMap(compilation->getResultFiles(), nullptr, true);
  compilation->CleanupFileList(compilation->getTempFiles());
  return status;
}

int run(ArrayRef<const char *> args) {
  StringRef name = sys::path::filename(args[0]);
  if (name == "swift-frontend") return runSwiftFrontend(args);
  if (name == "clang" || name == "clang++") return runClang(args);
  if (name == "ld" || name == "ld64.lld") return runLinker(args);
  if (name == "libtool" || name == "llvm-libtool-darwin") return xtool::runLibtool(args);
  if (name == "strip" || name == "bitcode_strip") return xtool::runObjcopy(args);
  errs() << "error: " << name << " isn't part of xtool's compiler\n";
  return 127;
}

/// Sends what the tools print to a file descriptor for as long as it lives.
class OutputRedirection {
  static void send(int target) {
    // A closed pipe is the reader's business, not the next tool's.
    for (raw_fd_ostream *stream : {&outs(), &errs()}) {
      stream->flush();
      stream->clear_error();
    }
    for (bool isError : {false, true}) dup2(target, xtoolOutput(isError));
  }

public:
  explicit OutputRedirection(int output) { send(output); }

  ~OutputRedirection() {
    static const int nowhere = open("/dev/null", O_WRONLY | O_CLOEXEC);
    send(nowhere);
  }
};

} // namespace

extern "C" int32_t xtool_compiler_run(
    int32_t argc, const char *const *argv, const char *directory, int32_t output) {
  if (argc < 1 || !argv) return 127;

  static std::mutex mutex;
  std::lock_guard<std::mutex> lock(mutex);

  static std::once_flag once;
  std::call_once(once, [] {
    InitializeAllTargetInfos();
    InitializeAllTargets();
    InitializeAllTargetMCs();
    InitializeAllAsmPrinters();
    InitializeAllAsmParsers();
    // Turns crashes and fatal errors into an exit status. It stays on: copies of the library ask
    // each other's handlers in the order in which they were installed.
    CrashRecoveryContext::Enable();
  });

  OutputRedirection redirection(output);
  SmallString<256> previousDirectory;
  if (directory) {
    sys::fs::current_path(previousDirectory);
    if (std::error_code error = sys::fs::set_current_path(directory)) {
      errs() << "error: can't use the folder " << directory << ": " << error.message() << '\n';
      return 1;
    }
  }

  CrashRecoveryContext context;
  // Removes unfinished files, and prints what the compiler was working on.
  context.DumpStackAndCleanupOnFailure = true;
  int status = 1;
  bool finished = context.RunSafelyOnThread(
      [&] { status = run(ArrayRef<const char *>(argv, argc)); }, stackSize);
  if (!finished) {
    status = context.RetCode ? context.RetCode : 1;
    remove_fatal_error_handler();
    if (CrashRecoveryContext::isCrash(status))
      errs() << "error: " << sys::path::filename(argv[0]) << " crashed (" << status << ")\n";
  }

  if (directory) sys::fs::set_current_path(previousDirectory);
  return status;
}

extern "C" int32_t xtool_compiler_interface(void) { return 2; }

extern "C" int32_t xtool_compiler_can_link(void) { return canLink; }

extern "C" const char *xtool_compiler_version(void) {
  // Callers ask for this first: later, a scanner and a compiler could start at the same time.
  initializeSwiftOnce();
  return XTOOL_SWIFT_VERSION;
}
