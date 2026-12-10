# lldb script: disassemble Core Data's optimized-model (.omo) writer and reader, and the
# Core Data functions they call (a few levels deep), to document the .omo format.
import lldb, re

ROOTS = [
    "+[NSManagedObjectModel(_NSInternalMethods) _debugOptimizedModelLayout]",
    "__70+[NSManagedObjectModel(_NSInternalMethods) _debugOptimizedModelLayout]_block_invoke",
    "-[NSManagedObjectModel(CoreDataSPI) _optimizedEncoding:]",
    "+[NSManagedObjectModel _newModelFromOptimizedEncoding:error:]",
]

def __lldb_init_module(debugger, internal_dict):
    target = debugger.GetSelectedTarget()
    seen = set()
    queue = [(name, 0) for name in ROOTS]
    while queue:
        name, depth = queue.pop(0)
        if name in seen or len(seen) > 120:
            continue
        seen.add(name)
        result = lldb.SBCommandReturnObject()
        debugger.GetCommandInterpreter().HandleCommand('disassemble -n "%s"' % name, result)
        text = result.GetOutput() or result.GetError()
        print("=== %s (depth %d)" % (name, depth))
        print(text)
        if depth >= 3:
            continue
        for callee in re.findall(r"CoreData`([^\s;+]+(?:\[[^\]]+\])?)", text):
            callee = callee.strip()
            if callee and callee not in seen and not callee.startswith("objc_"):
                queue.append((callee, depth + 1))
