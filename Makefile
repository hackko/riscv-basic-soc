# riscv-basic-soc
#
#   make run            build everything and run hello.c on the SoC (Verilator)
#   make spike          run the same hello.c on Spike
#   make asm            run the pure-assembly program on the SoC
#   make all-runs       all of the above
#   make dis APP=hello  disassemble a program
#   make TRACE=1 run    also dump build/wave.vcd (open with gtkwave)
#   make clean

APP     ?= hello
BUILD   := build
CROSS   ?= riscv64-unknown-elf-
CC      := $(CROSS)gcc
OBJCOPY := $(CROSS)objcopy
OBJDUMP := $(CROSS)objdump
SPIKE   ?= spike

CFLAGS  := -march=rv32im_zicsr -mabi=ilp32 -O2 -g -ffreestanding -nostdlib -nostartfiles \
           -fno-builtin -Wall -Isw/common
LDFLAGS := -T sw/common/link.ld -Wl,--no-relax -Wl,--no-warn-rwx-segments -static -lgcc

COMMON  := sw/common/start.S sw/common/platform.c

RTL     := third_party/picorv32/picorv32.v rtl/basic_soc.sv
VFLAGS  := --cc --exe --build -j 0 --top-module basic_soc -Wno-fatal -Wno-lint -Wno-style \
           --Mdir $(BUILD)/obj_dir
ifeq ($(TRACE),1)
VFLAGS  += --trace -CFLAGS -DVM_TRACE=1
SIMARGS := +trace
endif
SIM     := $(BUILD)/obj_dir/Vbasic_soc

.PHONY: run spike asm all-runs dis sim clean
.PRECIOUS: $(BUILD)/%.elf

# ---------------- simulator ----------------
sim: $(SIM)
$(SIM): $(RTL) sim/tb.cpp
	@mkdir -p $(BUILD)
	verilator $(VFLAGS) $(abspath $(RTL)) $(abspath sim/tb.cpp)

# ---------------- programs ----------------
$(BUILD)/%_soc.elf: sw/apps/%.c $(COMMON) sw/common/platform.h sw/common/link.ld
	@mkdir -p $(BUILD)
	$(CC) $(CFLAGS) -DPLATFORM_SOC $(COMMON) $< $(LDFLAGS) -o $@

$(BUILD)/%_spike.elf: sw/apps/%.c $(COMMON) sw/common/platform.h sw/common/link.ld
	@mkdir -p $(BUILD)
	$(CC) $(CFLAGS) -DPLATFORM_SPIKE $(COMMON) $< $(LDFLAGS) -o $@

$(BUILD)/asm_hello_soc.elf: sw/apps/asm_hello.S sw/common/link.ld
	@mkdir -p $(BUILD)
	$(CC) $(CFLAGS) $< -T sw/common/link.ld -Wl,--no-warn-rwx-segments -o $@

$(BUILD)/%.bin: $(BUILD)/%.elf
	$(OBJCOPY) -O binary $< $@

$(BUILD)/%.hex: $(BUILD)/%.bin
	python3 scripts/bin2hex.py $< $@

# ---------------- runs ----------------
run: $(SIM) $(BUILD)/$(APP)_soc.hex
	@echo "=== $(APP) on the SoC (Verilator) ==="
	$(SIM) +firmware=$(BUILD)/$(APP)_soc.hex $(SIMARGS)

spike: $(BUILD)/$(APP)_spike.elf
	@echo "=== $(APP) on Spike ==="
	$(SPIKE) --isa=rv32im_zicsr_zicntr -m0x80000000:0x10000 $<

asm: $(SIM) $(BUILD)/asm_hello_soc.hex
	@echo "=== asm_hello on the SoC (Verilator) ==="
	$(SIM) +firmware=$(BUILD)/asm_hello_soc.hex $(SIMARGS)

all-runs: run spike asm

dis: $(BUILD)/$(APP)_soc.elf
	$(OBJDUMP) -d --no-show-raw-insn $< | less

clean:
	rm -rf $(BUILD)
