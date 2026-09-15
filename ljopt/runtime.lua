local ir_dump = require('ljopt.ir_dump')
local ir_dump_utils = require('ljopt.ir_dump_utils')
local utils = require('ljopt.utils')

-- tests.coverage is a test-only module; when it is not installed
-- (e.g. a luarocks install without the test suite) toggling the
-- debug hook must be a no-op. Any other load failure is a real
-- error and must not be hidden.
local has_coverage, coverage = pcall(require, 'tests.coverage')
local toggle_debug_hook = function() end
if has_coverage then
    toggle_debug_hook = coverage.toggle_debug_hook()
elseif not tostring(coverage):find(
    "module 'tests.coverage' not found", 1, true) then
    error(coverage)
end

-- Disable print to avoid stdout modifications.
local function capture(f, ...)
    local result = {}
    local old = print
    _G.print = function(...)
        local args = {...}
        for i = 1, select('#', ...) do
            args[i] = tostring(args[i])
        end
        table.insert(result, table.concat(args, '\t'))
    end
    local ok, res = pcall(f, ...)
    _G.print = old
    return ok, res, table.concat(result, '\n')
end

local function load_chunk(lua_code, chunkname)
    local fn, err
    if chunkname then
        fn, err = loadstring(lua_code, chunkname)
    else
        fn, err = loadstring(lua_code)
    end
    if fn == nil then
        error(('cannot load Lua code: %s'):format(err))
    end
    return fn
end

-- Replaces the environment of fn, so fn must be a chunk loaded by
-- this module and never a caller's function.
local function record_chunk(fn, opt, is_debug_mode)
    -- Disable coverage to not interfere with recorded traces.
    toggle_debug_hook()
    local env = setmetatable({}, {__index = _G})
    local mt = getmetatable('string')
    setfenv(fn, env)
    local _, res = capture(ir_dump.record, fn, opt, is_debug_mode)
    -- Recover string metatable.
    debug.setmetatable('', mt)
    -- Enable coverage.
    toggle_debug_hook()
    return res
end

local function record_sandboxed(lua_code, opt, is_debug_mode, chunkname)
    return record_chunk(load_chunk(lua_code, chunkname), opt, is_debug_mode)
end

-- Records the code twice from a single loaded chunk, so both runs
-- map its functions to the same hot counters.
-- Also returns the "file:line" of every trace recorded by each
-- run (see ir_dump_utils), keyed by the same persistent uid.
-- The next recording resets the module table, so keep a
-- reference to the first run's snapshot before starting it.
local function record_both(lua_code, opt1, opt2, is_debug_mode, chunkname)
    local fn = load_chunk(lua_code, chunkname)
    local rec1 = record_chunk(fn, opt1, is_debug_mode)
    local locs1 = ir_dump_utils.ljopt_get_execution_locs()
    utils.debug_msg(string.rep('=', 60))
    local rec2 = record_chunk(fn, opt2, is_debug_mode)
    local locs2 = ir_dump_utils.ljopt_get_execution_locs()
    return rec1, rec2, locs1, locs2
end

return {
    capture = capture,
    record_both = record_both,
    record_sandboxed = record_sandboxed,
}
