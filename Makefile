# =============================================================================
# SPI Master/Slave IP -- Build & Verification
#   make            : lint + full Icarus Verilog regression
#   make lint       : Verilator -Wall lint check on RTL
#   make sim        : self-checking regression with Icarus Verilog
#   make verilator  : self-checking regression with Verilator (--binary --timing)
#   make waves      : generate build/tb_spi_system.vcd for GTKWave
#   make clean      : remove build artifacts
# =============================================================================

BUILD  := build
RTL    := rtl/spi_master.v rtl/spi_slave.v
TBS    := tb_spi_master tb_spi_slave tb_spi_system tb_spi_widths

VLOG   ?= iverilog
VVP    ?= vvp
VLT    ?= verilator
VLT_WNO := -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL \
           -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-SYNCASYNCNET
# Verilator's generated makefiles cannot build inside directories with spaces.
VLT_ROOT := $(shell d="/tmp/opencode"; [ -d "$$d" ] || d=/tmp; echo "$$d/spi_ip_vlt")

.PHONY: all lint sim verilator waves clean

all: lint sim

$(BUILD):
	mkdir -p $(BUILD)

lint:
	$(VLT) --lint-only -Wall --top-module spi_master rtl/spi_master.v
	$(VLT) --lint-only -Wall --top-module spi_slave  rtl/spi_slave.v
	@echo "RTL lint clean"

sim: $(BUILD) $(addprefix sim-,$(TBS))

sim-%: $(BUILD)
	$(VLOG) -g2012 -Wall -s $* -o $(BUILD)/$*.vvp $(RTL) tb/$*.v
	$(VVP) $(BUILD)/$*.vvp

verilator: $(BUILD) $(addprefix vlt-,$(TBS))

vlt-%: $(BUILD)
	mkdir -p $(VLT_ROOT)/$*
	$(VLT) --binary --timing --top-module $* -Wall -Wno-fatal $(VLT_WNO) \
	       --Mdir $(VLT_ROOT)/$* $(RTL) tb/$*.v > $(BUILD)/vlt_$*.log 2>&1
	$(VLT_ROOT)/$*/V$*

waves: $(BUILD)
	$(VLOG) -g2012 -Wall -DWAVE_DUMP -s tb_spi_system \
	        -o $(BUILD)/tb_spi_system_wave.vvp $(RTL) tb/tb_spi_system.v
	$(VVP) $(BUILD)/tb_spi_system_wave.vvp
	@echo "Wrote $(BUILD)/tb_spi_system.vcd"

clean:
	rm -rf $(BUILD) $(VLT_ROOT)
