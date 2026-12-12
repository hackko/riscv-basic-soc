// tb.cpp - Verilator testbench for basic_soc
//
// Drives the clock and reset, watches for the program to finish, and prints a summary.
// Usage: obj_dir/Vbasic_soc +firmware=build/hello_soc.hex [+trace] [+max-cycles=N]

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>

// TOP_T / TOP_H select the design: Vbasic_soc (default) or Vbasic_soc_xtor (make run-xtor)
#ifndef TOP_T
#define TOP_T Vbasic_soc
#define TOP_H "Vbasic_soc.h"
#endif
#include TOP_H
#include "verilated.h"
#if VM_TRACE
#include "verilated_vcd_c.h"
#endif

int main(int argc, char **argv) {
    auto ctx = std::make_unique<VerilatedContext>();
    ctx->commandArgs(argc, argv);
    auto top = std::make_unique<TOP_T>(ctx.get());

    unsigned long long max_cycles = 10000000;
    if (const char *s = ctx->commandArgsPlusMatch("max-cycles="))
        if (*s) max_cycles = strtoull(s + strlen("+max-cycles="), nullptr, 0);

#if VM_TRACE
    std::unique_ptr<VerilatedVcdC> tfp;
    if (*ctx->commandArgsPlusMatch("trace")) {
        ctx->traceEverOn(true);
        tfp = std::make_unique<VerilatedVcdC>();
        top->trace(tfp.get(), 99);
        tfp->open("build/wave.vcd");
        printf("[tb] writing build/wave.vcd\n");
    }
#endif

    unsigned long long cycle = 0;
    auto tick = [&] {
        top->clk = 0; top->eval();
#if VM_TRACE
        if (tfp) tfp->dump((uint64_t)(2 * cycle));
#endif
        top->clk = 1; top->eval();
#if VM_TRACE
        if (tfp) tfp->dump((uint64_t)(2 * cycle + 1));
#endif
        cycle++;
    };

    // Hold reset for a few cycles, then let the CPU run
    top->resetn = 0;
    for (int i = 0; i < 5; i++) tick();
    top->resetn = 1;

    int rc = 0;
    while (true) {
        tick();
        if (top->leds_changed) {
            char bar[9];
            for (int b = 0; b < 8; b++) bar[b] = (top->leds >> (7 - b)) & 1 ? '#' : '.';
            bar[8] = 0;
            printf("[tb] LEDS %s  (cycle %llu)\n", bar, cycle);
        }
        if (top->exit_valid) {
            rc = (int)top->exit_code;
            printf("[tb] program exited with code %d after %llu cycles\n", rc, cycle);
            break;
        }
        if (top->trap) {
            printf("[tb] CPU TRAP (illegal instruction or misaligned access) at cycle %llu\n", cycle);
            rc = 2;
            break;
        }
        if (cycle >= max_cycles) {
            printf("[tb] TIMEOUT after %llu cycles\n", cycle);
            rc = 3;
            break;
        }
    }
#if VM_TRACE
    if (tfp) tfp->close();
#endif
#ifdef HAS_XTOR_STATS
    printf("[tb] RAM accesses = %u (instruction fetches %u)  avg latency = %.2f cycles  max = %u\n",
           top->n_req, top->n_fetch, top->n_req ? (double)top->wait_total / top->n_req : 0.0, top->lat_max);
#endif
    top->final();
    return rc;
}
