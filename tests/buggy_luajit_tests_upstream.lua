-- This file contains regression tests for bugs that only exist in
-- upstream LuaJIT.

local test = require("tests.tap").test("ljopt")
local coverage = require("tests.coverage")

-- NOOP when environment variable LJOPT_COVERAGE is undefined.
coverage.enable()

test:plan(1)

-- https://github.com/LuaJIT/LuaJIT/issues/799
test:test("Invalid bufput_bufstr fold over lj_serialize_encode (LuaJIT#799)",
function(test)
    test:plan(2)
    -- string.buffer is not shipped by every LuaJIT build; skip when
    -- it is not available instead of failing the whole suite.
    if not pcall(require, "string.buffer") then
        test:skip("string.buffer is not available")
        test:skip("reproduce with SMT")
        return
    end
    -- The reproducer corrupts a value rather than raising an error,
    -- so it is checked symbolically once ljopt can model it.
    test:skip("reproduce in runtime")
    test:skip("reproduce using SMT")
end)

coverage.shutdown()

os.exit(test:check() == true and 0 or 1)
