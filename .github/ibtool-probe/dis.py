# lldb script: disassemble the functions that write compiled nibs, to document the order of a
# nib's key table. Static targets: every matching symbol. Running targets: the module named by
# the DIS_MODULE setting below is searched with image lookup (shared cache symbols).
import lldb, os, re

PATTERN = os.environ.get("DIS_PATTERN", r"LocalNibFactory|LocalUINibEncoder|localNibEncoder|LocalNibEncoding")
MODULE = os.environ.get("DIS_MODULE", "")


def __lldb_init_module(debugger, internal_dict):
    interp = debugger.GetCommandInterpreter()
    names = set()
    if MODULE:
        res = lldb.SBCommandReturnObject()
        interp.HandleCommand("image lookup -r -s '%s' %s" % (PATTERN, MODULE), res)
        names = set(re.findall(r"Summary: %s`(.+?)(?: \+ \d+)?$" % re.escape(MODULE), res.GetOutput() or "", re.M))
    else:
        rx = re.compile(PATTERN)
        for module in debugger.GetSelectedTarget().module_iter():
            for sym in module:
                n = sym.GetName() or ""
                if sym.GetType() == lldb.eSymbolTypeCode and rx.search(n):
                    names.add(n)
    names = sorted(names)
    print("=== FUNCTIONS (%d)" % len(names))
    for n in names:
        print(n)
    for n in names[:800]:
        out = lldb.SBCommandReturnObject()
        interp.HandleCommand('disassemble -n "%s"' % n.replace('"', '\\"'), out)
        print("=== %s" % n)
        print(out.GetOutput() or out.GetError())
