# lldb script: disassemble Core Data's optimized-model (.omo) writer and reader: every Core Data
# function whose name matches PATTERN (the per-class _writeIntoData:... methods and their
# readers), to document the .omo format.
import lldb, re

PATTERN = r"IntoData|FromData|_PFModel|uniquedStrings|uniquedData|_optimizedEncoding|OptimizedEncoding|_PFModelUtilities|_readFrom|withOptimized|fromOptimized|_newModelFromOptimized|_pfmodel|PFModelDecoder"

def __lldb_init_module(debugger, internal_dict):
    interp = debugger.GetCommandInterpreter()
    result = lldb.SBCommandReturnObject()
    interp.HandleCommand("image lookup -r -s '%s' CoreData" % PATTERN, result)
    names = sorted(set(re.findall(r"Summary: CoreData`(.+?)(?: \+ \d+)?$", result.GetOutput() or "", re.M)))
    print("=== FUNCTIONS (%d)" % len(names))
    for name in names:
        print(name)
    for name in names:
        out = lldb.SBCommandReturnObject()
        interp.HandleCommand('disassemble -n "%s"' % name, out)
        print("=== %s" % name)
        print(out.GetOutput() or out.GetError())
