-- This file contains regression tests for bugs that only exist in
-- upstream LuaJIT.

local ljopt = require("ljopt")
local ljopt_config = require("ljopt.config")
local smt = require("ljopt.smtlib2").new()
local test = require("tests.tap").test("ljopt")
local smt_constants = require('ljopt.smt_constants')
local coverage = require("tests.coverage")

local buggy_build = os.getenv("BUGGY_BUILD") == "1"
local reproducers_path = coverage.cwd() .. "/tests/reproducers/"

-- NOOP when environment variable LJOPT_COVERAGE is undefined.
coverage.enable()

test:plan(1)

-- Since not all nodes are implemented we should reset
-- STRICT_MODE here (e.g. for loops can be presented in tests).
ljopt_config.set_strict_mode(false)

local function read_reproducer_file(filename)
    local path = reproducers_path .. filename
    local file = io.open(path, "r")
    if not file then
        return nil
    end
    local buf = file:read("*a")
    file:close()
    return buf
end

-- Records LuaJIT traces, translates every trace to SMT-LIB and
-- checks the solver result. The buggy build must diverge (SAT),
-- the fixed one must be equivalent (UNSAT).
local function reproduce_bug_using_smt(chunk)
    local formulas = ljopt.ir.traces_to_smt(chunk)
    assert(next(formulas) ~= nil, "no SMT formulas")
    for _, formula in pairs(formulas) do
        local smt_formula = smt_constants.LJOPT_SMTLIB .. formula
        if not smt:parse(smt_formula) then
            return false
        end
        local smt_res = buggy_build and smt.result.SAT or smt.result.UNSAT
        if smt:check(smt_formula) ~= smt_res then
            return false
        end
    end

    return true
end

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
    local chunk = read_reproducer_file("lj_799.lua")
    -- The reproducer corrupts a value rather than raising an error,
    -- so it is checked symbolically.
    test:skip("reproduce in runtime")
    test:ok(reproduce_bug_using_smt(chunk), "reproduce using SMT")
end)

coverage.shutdown()

os.exit(test:check() == true and 0 or 1)
