local arith_utils = require('ljopt.ir.arith_utils')
local ir_node = require('ljopt.ir.ir_node_base')
local constants = require('ljopt.smt_constants')
local op_type = require('ljopt.ir.op_type')

local impls = {}

-- lj_serialize_encode (string.buffer.encode) internally uses the
-- global temporary string buffer. Modelled as an opaque string.
local SERIALIZE_ENCODE = 'lj_serialize_encode'
local SERIALIZE_OUT = 'serialize_out'

impls.IRNodeCALLAStr = {}
ir_node.extended(impls.IRNodeCALLAStr, ir_node.ir_node_base)

function impls.IRNodeCALLAStr.is_implemented(_flags, _type, _opcode,
                                            _left_op, right_op)
    return right_op ~= nil and right_op:is_lit()
        and right_op:get_lit() == SERIALIZE_ENCODE
end

-- lj_serialize_encode clobbers the global temporary buffer, which
-- the trace reaches via BUFHDR/BUFPUT. Havoc the buffer tracked
-- by the latest BUFHDR RESET, so a later BUFHDR APPEND reusing it
-- (LuaJIT#799) is not compared against the stale contents.
function impls.IRNodeCALLAStr:to_smt_lib(ctx)
    local out = ''
    local idx = ctx.string_buf_idx
    if idx ~= nil then
        local slot_id = arith_utils.const_str_to_memcell(
            constants.STRING_BUFF_SLOT
        )
        out = ctx.mem_stack:store_index(
            idx, slot_id, SERIALIZE_OUT, op_type.STR
        ) .. '\n'
    end
    -- The call is flagged as a guard (it may fail), but ljopt
    -- assumes it succeeds in both traces; pin its trace-exit bit.
    out = out
        .. ctx.te_stack:store(self:get_ssa_reference(), 'true') .. '\n'
    out = out .. ctx.op_stack:store(
        self:get_ssa_reference(), op_type.STR, SERIALIZE_OUT
    )
    return out
end

local function instance(node_str)
    return impls[node_str]
end

return {
    instance = instance,
}
