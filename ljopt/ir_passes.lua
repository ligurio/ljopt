-- IR analysis passes that run between node construction and
-- SMT-LIB emission.

------------------------------------------------------------------

-- Mark guards introduced by LJ's narrower as preconditions:
-- TEStackBV.store lifts them to top-level asserts so they don't
-- show up in the snap exit bitvector (where they'd produce a
-- spurious te-diff against unopt, which has no analogous IR).
local function mark_narrowed_refs(nodes, ctx)
    local marked = ctx.te_stack.narrowed_refs
    local sload_c = {}
    -- Refs derived from a C-flagged (int-convertible) SLOAD via
    -- pure int arithmetic (or a constant). The narrower emits
    -- overflow guards on a *chain* of such arithmetic (e.g.
    -- SUBOV(SUBOV(0, i), k)); only the first guard's operands are
    -- the C-SLOAD directly, the later ones must be recognised
    -- through the derived refs below.
    local narrowed = {}

    local function op_derived(op)
        if op == nil then return true end
        if op:is_ssa() then return narrowed[op:get_ssa()] == true end
        return true
    end

    local function op_direct_c(op)
        if op == nil then return true end
        if op:is_ssa() then return sload_c[op:get_ssa()] == true end
        return true
    end

    -- Guard ops the LJ narrower emits in trace prologue. All four
    -- prologue-guard patterns from lj_record.c:rec_for_loop and
    -- lj_record.c:rec_for_check fall in
    -- this set:
    --   * `int LE/GE op_C CONST` (FORL const stop/step bound)
    --   * `int LT/GE op_C 0` (FORL direction guard)
    --   * `int ADDOV op_C op_C` (FORL stop+step overflow)
    local NARROWING_GUARD = {
        LE = true, LT = true, GE = true, GT = true,
        EQ = true, NE = true,
        ULE = true, ULT = true, UGE = true, UGT = true,
        ADDOV = true, SUBOV = true, MULOV = true,
        ABC = true,
    }

    -- Int value ops that propagate the narrowed-derived property
    -- from their operands to their result. Deliberately limited
    -- to the ops LJ's narrower propagates through:
    -- narrow_conv_backprop() walks IR_ADD/IR_SUB, stripov
    -- rebuilds IR_ADDOV/IR_SUBOV/IR_MULOV, and int unary minus
    -- lowers to SUBOV(0, x). DIV is absent: lj_opt_narrow_arith()
    -- only int-narrows IR_ADD..IR_MUL (IR_ADD..IR_SUB w/o
    -- DUALNUM), and `/` stays an IR_DIV of type num.
    -- MOD (IRTI(IR_MOD)) is emitted by the narrower but is not
    -- needed to lift a chained overflow guard.
    local NARROW_DERIVED = {
        ADD = true, SUB = true, MUL = true, NEG = true,
        ADDOV = true, SUBOV = true, MULOV = true,
    }

    -- First pass: tag every SSA ref whose value comes from the
    -- narrower's int32 domain. A C-flagged SLOAD (C mode) is a
    -- number slot the narrower has proven convertible to int32
    -- at trace entry; such a ref, and the result of any int-
    -- typed op in NARROW_DERIVED whose operands are themselves
    -- tagged, is narrowed-derived. SSA definitions precede uses,
    -- so a single forward walk reaches the fixpoint; the second
    -- pass uses the tag to lift overflow guards on derived refs.
    for i = 1, table.getn(nodes) do
        local n = nodes[i]
        local sref = n:get_ssa_reference()
        if sref ~= nil then
            local l_op = n:get_left_op()
            local r_op = n:get_right_op()
            local opcode = n:get_opcode()
            if opcode == 'SLOAD' then
                local mode = r_op and r_op:get_lit() or ''
                if mode:find('C', 1, true) then
                    sload_c[sref] = true
                    narrowed[sref] = true
                end
            elseif NARROW_DERIVED[opcode] and n:get_type() == 'int' then
                if op_derived(l_op) and op_derived(r_op) then
                    narrowed[sref] = true
                end
            end
        end
    end

    -- Second pass: lift the narrowing guards to preconditions.
    local function op_is_zero(op)
        if op == nil then return false end
        if op:is_num() then return op:get_num() == 0 end
        if op:is_int() then return op:get_int() == 0 end
        return false
    end

    -- Unary minus narrowing emits `NE rc, 0` before
    -- `SUBOV 0, rc` when `rc` is in the narrowed int32 range.
    -- The NE guard is emitted by the narrower, not by user
    -- control flow, so it must be lifted like the paired
    -- overflow guard when `rc` is narrowed-derived.
    local function is_unm_zero_guard(i, l_op, r_op)
        local ref_op
        if l_op ~= nil and l_op:is_ssa() and op_is_zero(r_op) then
            ref_op = l_op
        elseif r_op ~= nil and r_op:is_ssa() and op_is_zero(l_op) then
            ref_op = r_op
        else
            return false
        end
        if not op_derived(ref_op) then return false end
        local next_node = nodes[i + 1]
        if next_node == nil or
            next_node:get_opcode() ~= 'SUBOV' or
            next_node:get_type() ~= 'int' then
            return false
        end
        local nl_op = next_node:get_left_op()
        local nr_op = next_node:get_right_op()
        local ref_sref = ref_op:get_ssa()
        return (op_is_zero(nl_op) and nr_op ~= nil and nr_op:is_ssa()
                and nr_op:get_ssa() == ref_sref) or
            (op_is_zero(nr_op) and nl_op ~= nil and nl_op:is_ssa()
                and nl_op:get_ssa() == ref_sref)
    end

    for i = 1, table.getn(nodes) do
        local n = nodes[i]
        local sref = n:get_ssa_reference()
        if sref ~= nil then
            local l_op = n:get_left_op()
            local r_op = n:get_right_op()
            local opcode = n:get_opcode()
            if NARROWING_GUARD[opcode] and n:get_type() == 'int' then
                local has_ssa = (l_op ~= nil and l_op:is_ssa()) or
                    (r_op ~= nil and r_op:is_ssa())
                local direct = op_direct_c(l_op) and op_direct_c(r_op)
                -- A chained overflow guard (operands are derived
                -- int refs, not the C-SLOAD directly) can only
                -- fire for loop values outside the domain the
                -- narrower assumes, so treat it as a precondition
                -- too. Only overflow guards qualify: an EQ/LE on
                -- a derived ref is real control flow (loop exit).
                local derived_ov =
                    (opcode == 'ADDOV' or opcode == 'SUBOV' or
                     opcode == 'MULOV') and
                    op_derived(l_op) and op_derived(r_op)
                local derived_unm = opcode == 'NE' and
                    is_unm_zero_guard(i, l_op, r_op)
                if has_ssa and
                    (direct or derived_ov or derived_unm) then
                    marked[sref] = true
                end
            end
        end
    end
end

return {
    mark_narrowed_refs = mark_narrowed_refs,
}
