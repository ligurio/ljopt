local ir_node = require('ljopt.ir.ir_node_base')

local impls = {}

-- TMPREF is a pointer to a temporary buffer slot passed to a C
-- call. ljopt models the buffer operations themselves, so the
-- pointer value is not needed. The node must not be treated as
-- NYI though: otherwise the calls consuming it (e.g. CALLA
-- lj_serialize_encode) are skipped as well -- see ir/CALLA.lua.
local IRNodeTMPREFBase = {}
ir_node.extended(IRNodeTMPREFBase, ir_node.ir_node_base)

impls.IRNodeTMPREFP32 = {}
ir_node.extended(impls.IRNodeTMPREFP32, IRNodeTMPREFBase)
impls.IRNodeTMPREFP64 = {}
ir_node.extended(impls.IRNodeTMPREFP64, IRNodeTMPREFBase)

function IRNodeTMPREFBase:to_smt_lib(_ctx)
    return ''
end

local function instance(node_str)
    return impls[node_str]
end

return {
    instance = instance,
}
