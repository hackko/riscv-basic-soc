#!/usr/bin/env python3
"""cycles.py - where do the cycles of a program come from?

Runs the SoC with +buslog, then attributes EVERY cycle to the instruction that was executing
(the time between two consecutive instruction fetches belongs to the earlier one) and groups
the result by function and by instruction type.

    python3 scripts/cycles.py                 # hello on the plain SoC
    python3 scripts/cycles.py --lat 8         # hello on the SoC with a LAT=8 memory (needs make run-xtor LAT=8 built)
    python3 scripts/cycles.py --first 20      # also print a timeline of the first 20 instructions

Accuracy: PicoRV32 overlaps work. It issues the fetch of the NEXT instruction before the current one has
finished (and a store/divide completes after that fetch). So the cost of a slow instruction (store, load, divide)
is sometimes counted on the instruction that follows it. The totals per function are reliable; the per-type averages
are approximate (e.g. 'divu' really takes ~40 cycles, but part of that shows up on its neighbour).

Note: PicoRV32 sometimes fetches the instruction AFTER a branch before it knows if the branch is taken
(a prefetch). Such fetches appear in the timeline but are not counted in the per-type averages.
"""
import argparse, collections, re, subprocess, sys

ap = argparse.ArgumentParser()
ap.add_argument("--app", default="hello")
ap.add_argument("--lat", type=int, default=0, help="0 = plain SoC; N = run-xtor build with LAT=N (JIT=0)")
ap.add_argument("--first", type=int, default=16)
a = ap.parse_args()

elf = f"build/{a.app}_soc.elf"
hexf = f"build/{a.app}_soc.hex"
sim = "build/obj_dir/Vbasic_soc" if a.lat == 0 else f"build/obj_xtor_L{a.lat}_J0/Vbasic_soc_xtor"

# ---- 1. run the simulation with the bus log
out = subprocess.run([sim, f"+firmware={hexf}", "+buslog"], capture_output=True, text=True).stdout
acc = [(int(c), k, int(ad, 16)) for c, k, ad in re.findall(r"\[bus\] (\d+) ([FLS]) ([0-9a-f]+) [0-9a-f]+", out)]
m = re.search(r"exited with code \d+ after (\d+) cycles", out)
total = int(m.group(1))

# ---- 2. disassembly: address -> (function, text)
dis = subprocess.run(["riscv64-unknown-elf-objdump", "-d", "--no-show-raw-insn", elf],
                     capture_output=True, text=True).stdout
insn, func, cur = {}, {}, "?"
for line in dis.splitlines():
    f = re.match(r"^[0-9a-f]+ <(.+)>:$", line)
    if f: cur = f.group(1); continue
    i = re.match(r"^\s*([0-9a-f]+):\t(\S+)\s*(.*)$", line)
    if i:
        ad = int(i.group(1), 16); insn[ad] = (i.group(2), i.group(3).split("#")[0].strip()); func[ad] = cur

# ---- 3. attribute cycles
fetches = [(c, ad) for c, k, ad in acc if k == "F"]
seg = []                                    # (instruction address, cycles spent, was the next fetch sequential?)
for (c0, a0), (c1, a1) in zip(fetches, fetches[1:]):
    seg.append((a0, c1 - c0, a1 == a0 + 4))
last_c, last_a = fetches[-1]
seg.append((last_a, total - last_c, False))
startup = fetches[0][0]

by_func = collections.defaultdict(lambda: [0, 0])
by_type = collections.defaultdict(list)
for ad, cyc, seq in seg:
    f = func.get(ad, "?"); by_func[f][0] += cyc; by_func[f][1] += 1
    op = insn.get(ad, ("?", ""))[0]
    if seq and op not in ("beq", "bne", "blt", "bge", "bltu", "bgeu", "jal", "jalr", "j", "ret", "jr", "call", "tail"):
        by_type[op].append(cyc)

print(f"program: {a.app}   memory: {'1-cycle RAM' if a.lat == 0 else f'LAT={a.lat}'}")
print(f"total cycles (what tb.cpp prints) : {total}")
print(f"  before the first fetch (reset + start) : {startup}")
print(f"  instructions fetched             : {len(fetches)}")
print(f"  sum of all segments              : {startup + sum(s[1] for s in seg)}  (must equal the total)\n")

print("=== cycles by function ===")
print(f"{'function':<22}{'cycles':>8}{'%':>7}{'instr':>8}{'cyc/instr':>11}")
for f, (cy, n) in sorted(by_func.items(), key=lambda x: -x[1][0])[:12]:
    print(f"{f:<22}{cy:>8}{100*cy/total:>6.1f}%{n:>8}{cy/n:>11.2f}")

print("\n=== cycles per instruction type (only when the next fetch was the next address) ===")
print(f"{'instr':<8}{'count':>7}{'min':>5}{'avg':>7}{'max':>5}")
for op, v in sorted(by_type.items(), key=lambda x: -len(x[1]))[:14]:
    print(f"{op:<8}{len(v):>7}{min(v):>5}{sum(v)/len(v):>7.2f}{max(v):>5}")

print(f"\n=== first {a.first} instructions ===")
print(f"{'fetched@':>9}  {'address':<10}{'cycles':>7}  instruction")
for (c, ad), (_, cyc, _) in list(zip(fetches, seg))[:a.first]:
    op, args = insn.get(ad, ("?", ""))
    print(f"{c:>9}  {ad:08x}  {cyc:>7}  {op} {args}")
