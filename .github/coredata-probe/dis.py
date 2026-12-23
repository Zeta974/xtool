# lldb script: disassemble Core Data's optimized-model (.omo) writer and reader: every Core Data
# function whose name matches PATTERN (the per-class _writeIntoData:... methods and their
# readers), to document the .omo format.
import lldb, re

PATTERN = r"IntoData|FromData|_PFModel|uniquedStrings|uniquedData|_optimizedEncoding|OptimizedEncoding|_PFModelUtilities|_readFrom|withOptimized|fromOptimized|_newModelFromOptimized|_pfmodel|PFModelDecoder|KnownKeysMapping|KnownKeysDictionary|KKDMapping|KKDRow|kkd|KKsD|NSSQLEntity|NSSQLForeign|NSSQLOptLock|NSSQLRelationship init|NSSQLToOne init|NSSQLModel init|NSSQLModel _|NSSQLProperty init|odious"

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
    # Core Data's helpers for the lookup tables may have no public name: follow their calls.
    done, queue = set(), []
    for name in names:
        if re.search(r"KnownKeys|kkd|NSSQLEntity (_gen|_add|init|_org|_fin|_tob|prop)|_generate", name):
            out = lldb.SBCommandReturnObject()
            interp.HandleCommand('disassemble -n "%s"' % name, out)
            queue += [(t, 1) for t in calls(out.GetOutput() or "")]
    while queue and len(done) < 400:
        address, depth = queue.pop(0)
        if address in done:
            continue
        done.add(address)
        out = lldb.SBCommandReturnObject()
        interp.HandleCommand("disassemble -a %s" % address, out)
        text = out.GetOutput() or ""
        print("=== CALLED %s depth %d" % (address, depth))
        print(text or out.GetError())
        if depth < 3:
            queue += [(t, depth + 1) for t in calls(text)]

def calls(text):
    # x86_64 and arm64 direct calls that stay in Core Data.
    return re.findall(r"(?:callq|jmp|bl)\s+(0x[0-9a-f]+)(?!.*(?:symbol stub|<\+\d+>))", text)
