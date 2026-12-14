# lldb script: disassemble the functions of the target that write compiled nibs, to
# document the order of a nib's key table.
import lldb, re

PATTERN = r"NibEncoder|NIBArchive|NibArchive|LocalNibFactory|LocalNibEncoding|localNibEncoder|IBUINib|encodedClassNameForClass"


def __lldb_init_module(debugger, internal_dict):
    target = debugger.GetSelectedTarget()
    rx = re.compile(PATTERN)
    names = set()
    for module in target.module_iter():
        for sym in module:
            n = sym.GetName() or ""
            if sym.GetType() == lldb.eSymbolTypeCode and rx.search(n) and "ibLNESupported" not in n:
                names.add(n)
    names = sorted(names)
    print("=== FUNCTIONS (%d)" % len(names))
    for n in names:
        print(n)
    interp = debugger.GetCommandInterpreter()
    for n in names[:800]:
        out = lldb.SBCommandReturnObject()
        interp.HandleCommand('disassemble -n "%s"' % n.replace('"', '\\"'), out)
        print("=== %s" % n)
        print(out.GetOutput() or out.GetError())
