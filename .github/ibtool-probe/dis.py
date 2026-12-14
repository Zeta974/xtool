# lldb script: disassemble every function of the target whose name looks like part of a nib
# archive writer (NIBArchive encoding: keys, values, objects, classes).
import lldb, re

PATTERN = r"(?i)(nib(archive|encoder|coder|writer|data)|LNE|keytable|uniqued|encodeObject|ArchiveWriter|IBUINib)"

def __lldb_init_module(debugger, internal_dict):
    target = debugger.GetSelectedTarget()
    rx = re.compile(PATTERN)
    names = set()
    for module in target.module_iter():
        for sym in module:
            n = sym.GetName() or ""
            if sym.GetType() == lldb.eSymbolTypeCode and rx.search(n):
                names.add(n)
    names = sorted(names)
    print("=== FUNCTIONS (%d)" % len(names))
    for n in names:
        print(n)
    interp = debugger.GetCommandInterpreter()
    for n in names[:1500]:
        out = lldb.SBCommandReturnObject()
        interp.HandleCommand('disassemble -n "%s"' % n.replace('"', '\\"'), out)
        print("=== %s" % n)
        print(out.GetOutput() or out.GetError())
