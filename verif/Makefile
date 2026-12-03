
# ==============================================================================
# RISC-V VERIFICATION MAKEFILE - STAGE 4
# ==============================================================================

# --- PATH DEFINITIONS ---
VERIF_DIR      := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
DESIGN_DIR     := $(abspath $(VERIF_DIR)/../code)
TESTS_BASE_DIR := $(VERIF_DIR)/tests
SIM_DIR        := $(VERIF_DIR)/Sim
OBJ_DIR        ?= $(VERIF_DIR)/obj_dir

# --- COMPILER CONFIGURATION ---
VERILATOR ?= verilator

# Stage 4 timeout configuration.
TIMEOUT ?= 100000

# TRACE=0 disables tracing.
# TRACE=1 enables normal tracing.
# TRACE=2 enables extended tracing.
TRACE ?= 0

# Additional user-defined Verilog macros.
# Example: make sim DEFINES="DEBUG FEATURE_X"
DEFINES ?=

TIMEOUT_FLAG := -DTIMEOUT=$(TIMEOUT)
USER_DEFINE_FLAGS := $(foreach define,$(DEFINES),-D$(define))

# --- TRACING CONFIGURATION ---
TRACE_FLAGS :=

ifeq ($(TRACE),0)
    TRACE_FLAGS += -DNO_WAVES
else ifeq ($(TRACE),1)
    TRACE_FLAGS += --trace
else ifeq ($(TRACE),2)
    TRACE_FLAGS += --trace --trace-structs --trace-depth 99
endif

# --- TEST SELECTION ---
TEST_DIR ?=
TEST ?=

MEM_FILE := $(if $(TEST),$(TEST_DIR)/$(TEST).x,$(TEST_DIR)/default.x)
FULL_PATH := $(TESTS_BASE_DIR)/$(MEM_FILE)
MEM_NAME := $(basename $(notdir $(MEM_FILE)))

# Find all test subdirectories.
ALL_TEST_DIRS := $(notdir $(patsubst %/,%,$(wildcard $(TESTS_BASE_DIR)/*/)))

# Count non-empty lines in the selected instruction program.
LINE_COUNT := $(strip $(shell [ -f "$(FULL_PATH)" ] && grep -c '[^[:space:]]' "$(FULL_PATH)" || echo 0))

# Automatically collect all design source files.
DESIGN_SRCS := $(wildcard $(DESIGN_DIR)/*.sv)

# --- CORE SIGNAL DETECTION ---
RV_CORE_FILE := $(DESIGN_DIR)/rv_core.sv

HAS_STALL := $(shell grep -Eq '(^|[[:space:]])(logic|wire|reg)[[:space:]].*\bstall\b' $(RV_CORE_FILE) 2>/dev/null && echo "-DHAS_STALL_SIGNAL")
HAS_FLUSH := $(shell grep -Eq '(^|[[:space:]])(logic|wire|reg)[[:space:]].*\b(flush|squash)\b' $(RV_CORE_FILE) 2>/dev/null && echo "-DHAS_FLUSH_SIGNAL")

EXTRA_FLAGS := $(HAS_STALL) $(HAS_FLUSH)

.PHONY: all clean help run run-all sim sim-all compile-tb

all: sim-all

$(SIM_DIR):
	@mkdir -p $(SIM_DIR)

# --- AUTOMATIC TESTBENCH SELECTION ---
ifeq ($(findstring insn-bmarks,$(TEST_DIR)),insn-bmarks)
    TB_SRC := $(VERIF_DIR)/rv_official_tb.sv
    TOP_MODULE := rv_official_tb
else
    TB_SRC := $(VERIF_DIR)/top_tb.sv
    TOP_MODULE := top_tb
endif

# --- VERILATOR BUILD ---
compile-tb: $(SIM_DIR)
	@if [ "$(QUIET_BUILD)" != "1" ]; then \
		echo "------------------------------------------------------------"; \
		echo "Building: V$(TOP_MODULE)"; \
		echo "Testbench: $(TB_SRC)"; \
		echo "Program: $(FULL_PATH)"; \
		echo "Timeout: $(TIMEOUT)"; \
		echo "Trace: $(TRACE)"; \
		echo "Defines: $(DEFINES)"; \
		echo "Build directory: $(OBJ_DIR)"; \
		echo "------------------------------------------------------------"; \
	fi
	@mkdir -p "$(OBJ_DIR)"
	@$(VERILATOR) -sv --cc --exe -j 0 \
		$(TIMEOUT_FLAG) $(USER_DEFINE_FLAGS) $(EXTRA_FLAGS) \
		--timing \
		$(TRACE_FLAGS) \
		--timescale 1ns/1ps \
		-I$(DESIGN_DIR) \
		-I$(VERIF_DIR) \
		--top-module $(TOP_MODULE) \
		-CFLAGS "-DVM_PREFIX=V$(TOP_MODULE) -DVL_TOP=V$(TOP_MODULE)" \
		-DSIMULATION \
		-DMEM_DEPTH=1048576 \
		-DMEM_PATH=\"$(FULL_PATH)\" \
		-DLINE_COUNT=$(LINE_COUNT) \
		$(TB_SRC) \
		$(DESIGN_SRCS) \
		$(VERIF_DIR)/tb_main_verilator.cpp \
		--Mdir "$(OBJ_DIR)" \
		-MAKEFLAGS "-s --no-print-directory" \
		--build -o V$(TOP_MODULE)

# --- SIMULATION EXECUTION ---
run: compile-tb
	@LOG_FILE="$(VERIF_DIR)/_results.txt"; \
	OUTPUT_FILE="$(VERIF_DIR)/sim_out.tmp"; \
	"$(OBJ_DIR)/V$(TOP_MODULE)" > "$$OUTPUT_FILE" 2>&1; \
	STATUS=$$?; \
	TIMESTAMP=$$(date '+%Y-%m-%d %H:%M:%S'); \
	CYCLES=$$(sed -n 's/.*Total Cycles[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$$OUTPUT_FILE" | tail -n1); \
	STALLS=$$(sed -n 's/.*Stalls[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$$OUTPUT_FILE" | tail -n1); \
	SQUASHES=$$(sed -n 's/.*Squashes[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$$OUTPUT_FILE" | tail -n1); \
	CPI=$$(sed -n 's/.*Final CPI[[:space:]]*:[[:space:]]*\([0-9.]*\).*/\1/p' "$$OUTPUT_FILE" | tail -n1); \
	CYCLES=$${CYCLES:-N/A}; \
	STALLS=$${STALLS:-N/A}; \
	SQUASHES=$${SQUASHES:-N/A}; \
	CPI=$${CPI:-N/A}; \
	if [ $$STATUS -eq 0 ] && grep -q "Test Passed" "$$OUTPUT_FILE"; then \
		RESULT=PASS; \
	else \
		RESULT=FAIL; \
	fi; \
	printf "%-30s %-20s %-8s %-12s %-8s %-10s %-6s\n" "$(MEM_NAME)" "$$TIMESTAMP" "$$RESULT" "$$CYCLES" "$$STALLS" "$$SQUASHES" "$$CPI" >> "$$LOG_FILE"; \
	cat "$$OUTPUT_FILE"; \
	rm -f "$$OUTPUT_FILE"; \
	for vcd in dump.vcd top_tb.vcd wave.vcd vlt_dump.vcd; do \
		if [ -f "$$vcd" ]; then \
			mv "$$vcd" "$(SIM_DIR)/$(MEM_NAME).vcd"; \
			break; \
		fi; \
	done; \
	if [ "$$RESULT" != PASS ]; then exit 1; fi

# --- RUN ALL PROGRAMS IN ONE TEST FOLDER ---
run-all: $(SIM_DIR)
ifeq ($(TEST_DIR),)
	@$(MAKE) --no-print-directory sim-all
else
	@rm -rf "$(OBJ_DIR)"; \
	LOG_FILE="$(VERIF_DIR)/_results.txt"; \
	printf "%s\n" "---------------------------------------------------------------------------------------------------" >> "$$LOG_FILE"; \
	printf "Test Directory: %-30s Date: %s\n" "$(TEST_DIR)" "$$(date '+%Y-%m-%d %H:%M:%S')" >> "$$LOG_FILE"; \
	printf "%-30s %-20s %-8s %-12s %-8s %-10s %-6s\n" "Test Name:" "Date/Time:" "Result:" "Cycles:" "Stalls:" "Squashed:" "CPI:" >> "$$LOG_FILE"; \
	printf "%s\n" "---------------------------------------------------------------------------------------------------" >> "$$LOG_FILE"; \
	for xfile in "$(TESTS_BASE_DIR)/$(TEST_DIR)"/*.x; do \
		[ -e "$$xfile" ] || continue; \
		name=$$(basename "$${xfile%.x}"); \
		echo ""; \
		echo "  >> Simulating: $$name"; \
		rm -rf "$(OBJ_DIR)"; \
		$(MAKE) --no-print-directory run \
			TEST_DIR="$(TEST_DIR)" TEST="$$name" \
			OBJ_DIR="$(OBJ_DIR)" \
			TRACE="$(TRACE)" TIMEOUT="$(TIMEOUT)" DEFINES="$(DEFINES)" \
			QUIET_BUILD=1 || exit 1; \
	done
endif

# --- SIMULATION TARGETS ---
sim:
	@if [ -z "$(TEST_DIR)" ]; then \
		echo "ERROR: TEST_DIR is required. Usage: make sim TEST_DIR=<folder> [TEST=<name>] [TRACE=0|1|2]"; \
		exit 1; \
	fi
	@if [ -z "$(TEST)" ]; then \
		$(MAKE) --no-print-directory run-all TEST_DIR="$(TEST_DIR)" \
			OBJ_DIR="$(OBJ_DIR)" \
			TRACE="$(TRACE)" TIMEOUT="$(TIMEOUT)" DEFINES="$(DEFINES)"; \
	else \
		rm -rf "$(OBJ_DIR)"; \
		$(MAKE) --no-print-directory run TEST_DIR="$(TEST_DIR)" TEST="$(TEST)" \
			OBJ_DIR="$(OBJ_DIR)" TRACE="$(TRACE)" TIMEOUT="$(TIMEOUT)" \
			DEFINES="$(DEFINES)"; \
	fi

# --- SIMULATE EVERY TEST FOLDER ---
sim-all:
	@echo "------------------------------------------------------------"
	@echo "Running all test folders in $(TESTS_BASE_DIR)"
	@echo "------------------------------------------------------------"
	@for dir in $(ALL_TEST_DIRS); do \
		echo ""; \
		echo "========================================"; \
		echo "Test folder: $$dir"; \
		echo "========================================"; \
		rm -rf "$(OBJ_DIR)"; \
		$(MAKE) --no-print-directory run-all \
			TEST_DIR="$$dir" \
			OBJ_DIR="$(OBJ_DIR)" \
			TRACE="$(TRACE)" TIMEOUT="$(TIMEOUT)" DEFINES="$(DEFINES)" || exit 1; \
	done

# ==============================================================================
# STANDALONE TESTBENCH RUNNER
# Usage: make tb-tb_control
#        make tb-tb_execute TRACE=1
# ==============================================================================

tb-%: $(SIM_DIR)
	@TB_NAME="$*"; \
	TB_FILE="$(VERIF_DIR)/$$TB_NAME.sv"; \
	TB_OBJ_DIR="$(VERIF_DIR)/obj_dir_tb_$$TB_NAME"; \
	echo "------------------------------------------------------------"; \
	echo "Compiling standalone testbench: $$TB_NAME"; \
	echo "Source: $$TB_FILE"; \
	echo "------------------------------------------------------------"; \
	if [ ! -f "$$TB_FILE" ]; then \
		echo "ERROR: Testbench file does not exist: $$TB_FILE"; \
		exit 1; \
	fi; \
	rm -rf "$$TB_OBJ_DIR"; \
	$(VERILATOR) --binary -sv -j 0 \
		--timing \
		$(TIMEOUT_FLAG) $(USER_DEFINE_FLAGS) \
		$(TRACE_FLAGS) \
		--timescale 1ns/1ps \
		-y "$(DESIGN_DIR)" \
		-v "$(DESIGN_DIR)/execute.sv" \
		+librescan \
		-I"$(DESIGN_DIR)" \
		-I"$(VERIF_DIR)" \
		--top-module "$$TB_NAME" \
		"$$TB_FILE" \
		--Mdir "$$TB_OBJ_DIR" \
		-o "V$$TB_NAME" || exit 1; \
	echo "Executing $$TB_NAME..."; \
	"$$TB_OBJ_DIR/V$$TB_NAME" || exit 1; \
	for vcd in "$$TB_NAME.vcd" dump.vcd wave.vcd; do \
		if [ -f "$$vcd" ]; then \
			mv "$$vcd" "$(SIM_DIR)/$$TB_NAME.vcd"; \
			echo "Waveform saved in $(SIM_DIR)"; \
			break; \
		fi; \
	done

# --- CLEANUP ---
clean:
	@echo "Cleaning simulation artifacts..."
	rm -rf "$(OBJ_DIR)" "$(SIM_DIR)"
	rm -rf "$(VERIF_DIR)"/obj_dir*
	rm -f "$(VERIF_DIR)/_results.txt"
	rm -f "$(VERIF_DIR)/sim_out.tmp"
	rm -f *.vcd

# --- HELP ---
help:
	@echo ""
	@echo "Supported commands:"
	@echo "  make sim-all"
	@echo "  make run-all TEST_DIR=<folder>"
	@echo "  make sim TEST_DIR=<folder>"
	@echo "  make sim TEST_DIR=<folder> TEST=<program>"
	@echo "  make tb-tb_control"
	@echo "  make tb-tb_decode_igen"
	@echo "  make tb-tb_execute"
	@echo "  make clean"
	@echo ""
	@echo "Configuration:"
	@echo "  TIMEOUT=100000 (default)"
	@echo "  TRACE=0 (off), TRACE=1 (normal), TRACE=2 (extended)"
	@echo "  DEFINES=\"NAME OTHER_NAME\""
	@echo ""
