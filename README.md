# riscv-basic-soc

The smallest useful RISC-V system, built to understand **how a RISC-V core is connected**
to memory and peripherals, and how the **same program** runs on real RTL (Verilator) and on
the official ISA simulator (Spike).

```
                       basic_soc.sv  (simulated by Verilator)
   +----------------------------------------------------------------------+
   |  PicoRV32 (RV32IM)                                                   |
   |    mem_valid / mem_addr / mem_wdata / mem_wstrb  ->                  |
   |    mem_ready / mem_rdata                         <-   address decoder |
   |                                                        |             |
   |           0x8000_0000  RAM 64 KiB  (program, data, stack)            |
   |           0x1000_0000  UART_TX   write a byte  -> printed            |
   |           0x1000_0004  SIM_EXIT  write a code  -> simulation ends    |
   |           0x1000_0008  LEDS      write 8 bits  -> testbench shows    |
   +----------------------------------------------------------------------+
         ^ +firmware=hello_soc.hex ($readmemh)        tb.cpp: clock, reset, LEDs, exit

   Same C program, other backend:  spike --isa=rv32im_zicsr_zicntr  hello_spike.elf
                                    (console + exit through HTIF tohost/fromhost)
```

## Quick start (Ubuntu 24.04 or WSL2)

```bash
bash scripts/setup_ubuntu.sh   # Verilator, riscv64-unknown-elf-gcc, Spike (built from source, once)
make run                       # hello.c on the SoC (Verilator)
make spike                     # the same hello.c on Spike
make asm                       # a program written only in assembly
```

Expected output of `make run` (end):

```
Hello from RISC-V!
fib(30)      = 832040
123 * 456    = 56088
100000 / 7   = 14285
sorted       = -30 -7 0 8 15 23 42 99
address of data[] = 0x8000ffb0 (stack)
[tb] LEDS .......#  (cycle 11293)
...
compute instructions = 355
compute cycles       = 1965
CPI x100             = 553
bye
[tb] program exited with code 0 after 15573 cycles
```

`make spike` prints the same results with `compute cycles = 354` and `CPI x100 = 99`: Spike
is an ISA model (one instruction per "cycle"), PicoRV32 is a real multi-cycle core
(CPI ~5.5). Same instructions, different timing. That is the difference between an
architectural reference model and RTL.

## Files

| File | What it is |
| --- | --- |
| `rtl/basic_soc.sv` | Core + RAM + address decoder + UART/EXIT/LEDS registers (~130 lines) |
| `sim/tb.cpp` | Verilator testbench: clock, reset, LED display, exit, timeout, `+trace` |
| `sw/common/start.S` | First instructions after reset: stack, clear .bss, call `main` |
| `sw/common/link.ld` | Memory layout (RAM at 0x80000000, same as Spike) |
| `sw/common/platform.c/.h` | Board support: MMIO for the SoC, HTIF for Spike |
| `sw/apps/hello.c` | Test program: print, fib, mul/div, sort, LEDs, performance counters |
| `sw/apps/asm_hello.S` | Same idea with no C at all |
| `scripts/bin2hex.py` | ELF binary -> hex words for `$readmemh` |
| `scripts/setup_ubuntu.sh` | Installs every tool |
| `third_party/picorv32/` | The RISC-V core (YosysHQ, ISC license) |

## Learn it

The full step-by-step guide (in Spanish) is **[docs/GUIA.md](docs/GUIA.md)**: tools, boot
sequence instruction by instruction, the bus handshake in the waveform, MMIO, how Spike
prints through HTIF, and exercises (add a peripheral, a timer, change the RAM latency...).

## Related projects

- [riscv-verilator-tests](https://github.com/hackko/riscv-verilator-tests): the official
  `riscv-tests` on this kind of SoC, compared instruction by instruction against Spike.
- [mini-npu](https://github.com/hackko/mini-npu): a RISC-V core scheduling a matrix-multiply
  tile through submission/completion queues, like an AI accelerator.

## License

MIT (see `LICENSE`). PicoRV32: ISC (`third_party/picorv32/LICENSE`).
