# This way everything works as expected ever for
# `make -C /path/to/project` or
# `make -f /path/to/project/Makefile`.
MAKEFILE_PATH := $(abspath $(lastword $(MAKEFILE_LIST)))
PROJECT_DIR := $(patsubst %/,%,$(dir $(MAKEFILE_PATH)))

LUACOV_REPORT := $(PROJECT_DIR)/luacov.report.out
LUACOV_STATS := $(PROJECT_DIR)/luacov.stats.out

LUA_PATH_ROCKS=$(shell luarocks path --lr-path)
LUA_PATH="${LUA_PATH_ROCKS};./?/init.lua;;"

# Don't forget to update the commit hash in .envrc.
LUAJIT_REPO ?= https://github.com/tarantool/luajit
LUAJIT_TAG ?= ab1477848bcdeaf667c34f87755a11015c81ac8a
LUAJIT_BUGGY_REPO ?= https://github.com/tarantool/luajit
LUAJIT_BUGGY_TAG ?= 203a98682e925d3740291db26184b8a847857943~
# Upstream LuaJIT pair used by upstream-only regression tests.
# The buggy one is the parent of the fix, the fixed one is the fix
# commit itself.
LUAJIT_UPSTREAM_REPO ?= https://github.com/LuaJIT/LuaJIT
LUAJIT_UPSTREAM_BUGGY_TAG ?= c929efc0395296a6a1c70c572b2df71bdfca966f
LUAJIT_UPSTREAM_FIXED_TAG ?= 5935564c3bd0d807327e94f916abf826f5c4bb70
# Extra flags passed to CMake when building LuaJIT, e.g.
# `-DLUAJIT_NUMMODE=2` to build a DUALNUM variant.
LUAJIT_CMAKE_FLAGS ?=
# LuaJIT is built in DUALNUM mode when LUAJIT_NUMMODE=2 is passed
# via CMake. The test suite needs to know the mode, so pass it in
# the environment instead of probing LuaJIT internals.
LUAJIT_DUALNUM := $(if $(findstring NUMMODE=2,$(LUAJIT_CMAKE_FLAGS)),1,0)
export LUAJIT_DUALNUM
# Keep single-number and DUALNUM builds in separate directories.
LUAJIT_BUILD_SUFFIX := $(if $(filter 1,$(LUAJIT_DUALNUM)),-dualnum,)
# Match the CI settings for the test suite: loop formulas need more
# than the 120s solver timeout used by default, and a deeper loop
# unroll makes some of them undecidable. Variables set in the
# environment still take precedence.
LJOPT_SMT_TIMEOUT ?= 300
LJOPT_LOOP_UNROLL_N ?= 2
export LJOPT_SMT_TIMEOUT
export LJOPT_LOOP_UNROLL_N
BUILD_DIR := $(PROJECT_DIR)/build
LUAJIT_DIR := $(BUILD_DIR)/luajit_$(LUAJIT_TAG)$(LUAJIT_BUILD_SUFFIX)
LUA_BIN := $(LUAJIT_DIR)/src/luajit
LUA_BUGGY_DIR := $(BUILD_DIR)/luajit_$(LUAJIT_BUGGY_TAG)$(LUAJIT_BUILD_SUFFIX)
LUA_BUGGY_BIN := $(LUA_BUGGY_DIR)/src/luajit
LUA_UPSTREAM_BUGGY_BIN := $(BUILD_DIR)/luajit_$(LUAJIT_UPSTREAM_BUGGY_TAG)/src/luajit
LUA_UPSTREAM_FIXED_BIN := $(BUILD_DIR)/luajit_$(LUAJIT_UPSTREAM_FIXED_TAG)/src/luajit

CLEANUP_FILES  = ${LUACOV_STATS}
CLEANUP_FILES += ${LUACOV_REPORT}
CLEANUP_FILES += ${BUILD_DIR}

all: check test


# @1 - LuaJIT repository URL
# @2 - commit to build LuaJIT on
# @3 - build directory
# @4 - build system: "cmake" (tarantool fork) or "make" (upstream)
# @5 - extra CMake flags (e.g. -DLUAJIT_NUMMODE=2 for DUALNUM)
define build_luajit
	@if [ ! -d "$(3)" ]; then \
		git clone $(1) $(3); \
	fi
	@cd $(3) && \
		echo "Reset to $(2)..." && \
		git reset --hard $(2) && \
		echo "Applying patches..." && \
		git apply $(PROJECT_DIR)/lua_patches/*.patch && \
		if [ "$(4)" = "cmake" ]; then \
			cmake -DCMAKE_POLICY_VERSION_MINIMUM=3.5 -DCMAKE_BUILD_TYPE=RelWithDebInfo -DCMAKE_INSTALL_PREFIX=$(3) $(5) && \
			echo "Building..." && \
			$(MAKE) install; \
		else \
			echo "Building..." && \
			$(MAKE) -j$(shell nproc); \
		fi
endef

$(LUA_BIN):
	@echo "Building LuaJIT $(LUAJIT_TAG)"
	$(call build_luajit,$(LUAJIT_REPO),$(LUAJIT_TAG),$(BUILD_DIR)/luajit_$(LUAJIT_TAG)$(LUAJIT_BUILD_SUFFIX),cmake,$(LUAJIT_CMAKE_FLAGS))

$(LUA_BUGGY_BIN):
	@echo "Building buggy LuaJIT $(LUAJIT_BUGGY_TAG)"
	$(call build_luajit,$(LUAJIT_BUGGY_REPO),$(LUAJIT_BUGGY_TAG),$(BUILD_DIR)/luajit_$(LUAJIT_BUGGY_TAG)$(LUAJIT_BUILD_SUFFIX),cmake,$(LUAJIT_CMAKE_FLAGS))

$(LUA_UPSTREAM_BUGGY_BIN):
	@echo "Building upstream buggy LuaJIT $(LUAJIT_UPSTREAM_BUGGY_TAG)"
	$(call build_luajit,$(LUAJIT_UPSTREAM_REPO),$(LUAJIT_UPSTREAM_BUGGY_TAG),$(BUILD_DIR)/luajit_$(LUAJIT_UPSTREAM_BUGGY_TAG),make,)

$(LUA_UPSTREAM_FIXED_BIN):
	@echo "Building upstream fixed LuaJIT $(LUAJIT_UPSTREAM_FIXED_TAG)"
	$(call build_luajit,$(LUAJIT_UPSTREAM_REPO),$(LUAJIT_UPSTREAM_FIXED_TAG),$(BUILD_DIR)/luajit_$(LUAJIT_UPSTREAM_FIXED_TAG),make,)

build: $(LUA_BIN)

# Print the directory of the pinned LuaJIT build. CI uses it to
# point luarocks and the binaries at the freshly built LuaJIT.
print-luajit-dir:
	@echo $(LUAJIT_DIR)

build-upstream: $(LUA_UPSTREAM_BUGGY_BIN) $(LUA_UPSTREAM_FIXED_BIN)
deps:
	@echo "Setup dependencies"
	@luarocks install --local checks
	@luarocks install --local luacheck 0.25.0
	@luarocks install --local luacov 0.15.0

install:
	@install -d -m 755 $(LUADIR)/ljopt
	@install -m 644 $(PROJECT_DIR)/ljopt/*.lua $(LUADIR)/ljopt

check: luacheck lint

luacheck:
	@luacheck --config $(PROJECT_DIR)/.luacheckrc --codes $(PROJECT_DIR)

lint:
	@luarocks lint ljopt-scm-1.rockspec

test: $(LUA_BUGGY_BIN) $(LUA_BIN)
	@echo "Run regression tests"
	LUA_PATH=$(LUA_PATH) $(LUA_BIN) $(PROJECT_DIR)/tests/tests.lua
	@echo "Run unit tests"
	LUA_PATH=$(LUA_PATH) $(LUA_BIN) $(PROJECT_DIR)/tests/unit_tests.lua
	LUA_PATH=$(LUA_PATH) $(LUA_BIN) $(PROJECT_DIR)/tests/ir_tests.lua
	$(MAKE) test-buggy

test-buggy: $(LUA_BUGGY_BIN) $(LUA_BIN)
	@echo "Run buggy LuaJIT tests on old version"
	BUGGY_BUILD=1 LUA_PATH=$(LUA_PATH) $(LUA_BUGGY_BIN) $(PROJECT_DIR)/tests/buggy_luajit_tests.lua
	@echo "Run buggy LuaJIT tests on current version"
	LUA_PATH=$(LUA_PATH) $(LUA_BIN) $(PROJECT_DIR)/tests/buggy_luajit_tests.lua

# Upstream-only bugs (e.g. bugs that need string.buffer) are checked
# against a dedicated upstream pair.
# The in-tree build has no installed jit.* Lua modules, so add its
# src/ directory to LUA_PATH.
UPSTREAM_BUGGY_PATH = $(BUILD_DIR)/luajit_$(LUAJIT_UPSTREAM_BUGGY_TAG)/src/?.lua
UPSTREAM_FIXED_PATH = $(BUILD_DIR)/luajit_$(LUAJIT_UPSTREAM_FIXED_TAG)/src/?.lua
test-upstream: $(LUA_UPSTREAM_BUGGY_BIN) $(LUA_UPSTREAM_FIXED_BIN)
	@echo "Run upstream buggy LuaJIT tests on buggy version"
	UPSTREAM_BUILD=1 BUGGY_BUILD=1 LUA_PATH="$(UPSTREAM_BUGGY_PATH);$(LUA_PATH_ROCKS);./?/init.lua;;" \
		$(LUA_UPSTREAM_BUGGY_BIN) $(PROJECT_DIR)/tests/buggy_luajit_tests.lua
	@echo "Run upstream buggy LuaJIT tests on current version"
	UPSTREAM_BUILD=1 LUA_PATH="$(UPSTREAM_FIXED_PATH);$(LUA_PATH_ROCKS);./?/init.lua;;" \
		$(LUA_UPSTREAM_FIXED_BIN) $(PROJECT_DIR)/tests/buggy_luajit_tests.lua

$(LUACOV_STATS):
	LJOPT_COVERAGE=1 $(MAKE) test
	LJOPT_COVERAGE=1 $(MAKE) test-upstream

# Cheap check that the z3 backend still works.
test-z3-smoke: $(LUA_BIN)
	@echo "Smoke-test the z3 backend"
	LJOPT_SMT=z3 LUA_PATH=$(LUA_PATH) $(LUA_BIN) $(PROJECT_DIR)/tests/ir_tests.lua

coverage: $(LUACOV_STATS)
	@sed -i -e 's@'"$$(realpath .)"'/@@' $(LUACOV_STATS)
	@cd $(PROJECT_DIR) && luacov ^ljopt
	@grep -A999 '^Summary' $(LUACOV_REPORT)

clean:
	@rm -rf ${CLEANUP_FILES}

.PHONY: test test-buggy test-upstream install coverage
.PHONY: luacheck check deps print-luajit-dir
.PHONY: build build-upstream
