# Stage 4 simulation. Images are selected at run time with +MEM_PATH.
VERIF_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
DESIGN_DIR ?= $(abspath $(VERIF_DIR)/../code)
TESTS := $(VERIF_DIR)/tests
SIM_DIR := $(VERIF_DIR)/Sim
OBJ_ROOT ?= $(VERIF_DIR)/obj_dir
VERILATOR ?= verilator
JOBS ?= 2
TIMEOUT ?= 100000
TRACE ?= 0
DEFINES ?=
EXTRA_FLAGS ?=
TEST_DIR ?=
TEST ?=
IMAGE ?= $(TESTS)/$(TEST_DIR)/$(TEST).x
TRACE_FLAGS := $(if $(filter 0,$(TRACE)),-DNO_WAVES,--trace $(if $(filter 2,$(TRACE)),--trace-structs --trace-depth 99))
FLAGS := $(addprefix -D,$(DEFINES)) $(EXTRA_FLAGS)
empty :=
space := $(empty) $(empty)
# Separate concurrent builds when flags, timeout, tracing or the harness differ.
CONFIG := t$(TIMEOUT)-v$(TRACE)$(subst $(space),_,$(strip $(FLAGS)))
DESIGN_SRCS := $(sort $(wildcard $(DESIGN_DIR)/*.sv))
TOP := top_tb
TB_SRC := $(VERIF_DIR)/top_tb.sv
ifeq ($(TEST_DIR),insn-bmarks)
TOP := rv_official_tb
TB_SRC := $(VERIF_DIR)/rv_official_tb.sv
else ifeq ($(TEST_DIR),pipeline_tests)
TOP := tb_paradoxtests
TB_SRC := $(VERIF_DIR)/paradoxtests/paradoxtests_pipeline_checks.sv $(VERIF_DIR)/paradoxtests/tb_paradoxtests.sv
endif
OBJ_DIR ?= $(OBJ_ROOT)/$(TOP)/$(CONFIG)
BINARY := $(OBJ_DIR)/V$(TOP)
SUITES := $(notdir $(patsubst %/,%,$(wildcard $(TESTS)/*/)))

.PHONY: all sim sim-all run run-all run-image compile-tb clean help
all: sim-all

compile-tb:
	@mkdir -p "$(OBJ_DIR)"
	@$(VERILATOR) --cc --exe --build -sv --timing --assert --timescale 1ns/1ps -j $(JOBS) \
		$(TRACE_FLAGS) $(FLAGS) -DTIMEOUT=$(TIMEOUT) -DSIMULATION \
		-I"$(DESIGN_DIR)" -I"$(VERIF_DIR)" --top-module $(TOP) \
		-CFLAGS "-DVL_TOP=V$(TOP)" $(TB_SRC) $(DESIGN_SRCS) \
		"$(VERIF_DIR)/tb_main_verilator.cpp" --Mdir "$(OBJ_DIR)" -o V$(TOP)

run: compile-tb
	@$(MAKE) --no-print-directory run-image

run-image:
	@test -s "$(IMAGE)" || { echo "Missing or empty program: $(IMAGE)" >&2; exit 1; }
	@mkdir -p "$(SIM_DIR)"
	@log=$$(mktemp); trap 'rm -f "$$log"' EXIT; \
	name="$$(basename "$(IMAGE)" .x)"; \
	"$(BINARY)" "+MEM_PATH=$(abspath $(IMAGE))" "+TEST=$$name" "$(SIM_DIR)/$$name.vcd" $(SIM_ARGS) > "$$log" 2>&1; status=$$?; \
	cat "$$log"; \
	if [ $$status -eq 0 ] && { grep -Fxq 'Test Passed' "$$log" || awk -v name="$$name" '$$1 == "paradoxtests_pass" && $$2 == name {found=1} END {exit !found}' "$$log"; }; then \
	  result=PASS; else result=FAIL; fi; \
	cycles=$$(awk -F: '/Total Cycles/ {print $$2}' "$$log"); \
	printf '%-30s %s %s\n' "$$name" "$$result" "$$cycles" >> "$(VERIF_DIR)/_results.txt"; \
	test "$$result" = PASS

ifeq ($(strip $(TEST_DIR)),)
run-all: sim-all
else
run-all: compile-tb
	@set -e; set -- "$(TESTS)/$(TEST_DIR)"/*.x; \
	test -f "$$1" || { echo "No program images in $(TEST_DIR)" >&2; exit 1; }; \
	for image do $(MAKE) --no-print-directory run-image IMAGE="$$image"; done
endif

ifneq ($(strip $(TEST)),)
sim: run
else ifeq ($(origin IMAGE),command line)
sim: run
else
sim: run-all
endif

sim-all:
	@set -e; for suite in $(SUITES); do \
	  $(MAKE) --no-print-directory run-all TEST_DIR="$$suite"; \
	done

# The standalone unit benches supply their own stimulus, including intentionally
# invalid protocol inputs. CI also runs the SB bench with assertions enabled.
tb-%:
	@mkdir -p "$(SIM_DIR)" "$(OBJ_ROOT)/unit/$*/$(CONFIG)"
	@$(VERILATOR) --binary -sv --timing -j $(JOBS) $(TRACE_FLAGS) $(FLAGS) \
		--timescale 1ns/1ps -DTIMEOUT=$(TIMEOUT) -I"$(DESIGN_DIR)" -I"$(VERIF_DIR)" \
		-y "$(DESIGN_DIR)" -v "$(DESIGN_DIR)/execute.sv" +librescan \
		--top-module "$*" "$(VERIF_DIR)/$*.sv" --Mdir "$(OBJ_ROOT)/unit/$*/$(CONFIG)"
	@cd "$(SIM_DIR)" && "$(OBJ_ROOT)/unit/$*/$(CONFIG)/V$*" "+MEM_PATH=$(TESTS)/sample-bmarks/test1.x"

clean:
	$(RM) -r "$(VERIF_DIR)/obj_dir" "$(SIM_DIR)"
	$(RM) "$(VERIF_DIR)/_results.txt"

help:
	@echo 'make sim-all | sim TEST_DIR=<suite> [TEST=<name>] | run IMAGE=/path/program.x'
	@echo 'make tb-tb_execute | compile-tb [TRACE=0|1|2] [DEFINES="NAME NAME=value"]'
