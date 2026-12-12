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
| `rtl/mem_responder_xtor.sv` | **Memory responder transactor**: answers the core's bus requests with configurable latency (+ random jitter) and keeps statistics |
| `rtl/basic_soc_xtor.sv` | Same SoC, but its RAM/peripherals are answered by the responder (`make run-xtor`) |
| `sim/tb.cpp` | Verilator testbench: clock, reset, LED display, exit, timeout, `+trace` |
| `sw/common/start.S` | First instructions after reset: stack, clear .bss, call `main` |
| `sw/common/link.ld` | Memory layout (RAM at 0x80000000, same as Spike) |
| `sw/common/platform.c/.h` | Board support: MMIO for the SoC, HTIF for Spike |
| `sw/apps/hello.c` | Test program: print, fib, mul/div, sort, LEDs, performance counters |
| `sw/apps/asm_hello.S` | Same idea with no C at all |
| `scripts/bin2hex.py` | ELF binary -> hex words for `$readmemh` |
| `scripts/setup_ubuntu.sh` | Installs every tool |
| `third_party/picorv32/` | The RISC-V core (YosysHQ, ISC license) |

## Where do the cycles come from?

```bash
make run
./build/obj_dir/Vbasic_soc +firmware=build/hello_soc.hex +statelog=70   # the core's state, cycle by cycle
python3 scripts/cycles.py                                               # every cycle attributed to a function / instruction type
```

`+buslog` prints every bus access (`F` fetch, `L` load, `S` store); `+statelog=N` prints the PicoRV32
internal state (fetch, ld_rs1, exec, stmem...) for the first N cycles. `scripts/cycles.py` uses the bus log
to split the total cycle count; its sum equals the number printed by the testbench.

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

## Responder transactor: a slow, configurable memory

In `basic_soc.sv` every access takes 1 cycle. Real memories do not. `make run-xtor` runs the same
program with the RAM answered by `rtl/mem_responder_xtor.sv`: it accepts the request, waits
`LAT + (random & JIT)` cycles, does the read/write, and answers. It also counts accesses and latencies.

```bash
make run-xtor LAT=1            # identical to the plain SoC (15573 cycles)
make run-xtor LAT=8            # fixed 8-cycle memory
make run-xtor LAT=4 JIT=3      # 4..7 cycles, pseudo-random (same sequence every run)
make run-xtor LAT=4 JIT=3 SIMARGS=+xtrace   # prints the first accesses with the latency chosen
```

Measured with `hello.c` (same output every time; only the timing changes):

| LAT | JIT | avg latency | total cycles | compute cycles |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 0 | 1.00 | 15573 | 1965 |
| 2 | 0 | 2.00 | 18584 | 2476 |
| 4 | 0 | 4.00 | 24606 | 3498 |
| 8 | 0 | 8.00 | 36905 | 5542 |
| 16 | 0 | 16.00 | 61121 | 9630 |
| 4 | 3 | 5.50 | 29309 | 4275 |
| 4 | 7 | 7.50 | 35379 | 5322 |
| 1 | 15 | 8.55 | 38563 | 5612 |

The core is in-order and waits for every access, so latency adds directly to run time; the
computed results and the 355 instructions of the computation never change.
One observation not investigated here: for LAT=8 and above (and with jitter) the RAM access count is
3109 instead of 3091. Finding out why (compare `+xtrace` runs) is a good exercise.
