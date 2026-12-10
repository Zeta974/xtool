# lldb script: log every buffer passed to CommonCrypto's digest functions.
import lldb

def __lldb_init_module(debugger, internal_dict):
    target = debugger.GetSelectedTarget()
    for name in ["CC_SHA1", "CC_SHA1_Update", "CC_SHA256", "CC_SHA256_Update", "CC_MD5", "CC_MD5_Update",
                 "CCDigest", "CCDigestUpdate", "CC_SHA512", "CC_SHA512_Update"]:
        bp = target.BreakpointCreateByName(name)
        bp.SetScriptCallbackFunction("trace.on_hash")

def on_hash(frame, bp_loc, internal_dict):
    name = frame.GetFunctionName() or "?"
    def reg(n):
        return frame.FindRegister(n).GetValueAsUnsigned()
    if name.endswith("Update") or name == "CCDigest":
        pointer, length = reg("x1"), reg("x2")
    else:
        pointer, length = reg("x0"), reg("x1")
    data = b""
    if length:
        error = lldb.SBError()
        data = frame.GetThread().GetProcess().ReadMemory(pointer, min(length, 65536), error) or b""
    caller = frame.parent.GetFunctionName() if frame.parent else "?"
    print("HASH %s len=%d from=%s data=%s" % (name, length, caller, data.hex()), flush=True)
    return False
