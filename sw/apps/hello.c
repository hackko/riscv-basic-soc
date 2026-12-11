/*
 * hello.c - first program for the basic SoC (also runs on Spike).
 * Shows: printing, arithmetic with the M extension, loops, memory, and performance counters.
 */
#include <stdint.h>
#include "platform.h"

static uint32_t fibonacci(uint32_t n) {
    uint32_t a = 0, b = 1;
    for (uint32_t i = 0; i < n; i++) { uint32_t t = a + b; a = b; b = t; }
    return a;
}

static void bubble_sort(int32_t *v, int n) {
    for (int i = 0; i < n - 1; i++)
        for (int j = 0; j < n - 1 - i; j++)
            if (v[j] > v[j + 1]) { int32_t t = v[j]; v[j] = v[j + 1]; v[j + 1] = t; }
}

int main(void) {
    print_str("Hello from RISC-V!\n");

    /* volatile: forces the CPU to compute these at run time (otherwise GCC does it) */
    volatile uint32_t n = 30, x = 123, y = 456, big = 100000, d = 7;
    int32_t data[8] = {42, -7, 15, 0, 99, -30, 8, 23};

    /* measure only the computation, not the printing */
    uint32_t c0 = read_cycles(), i0 = read_instret();
    uint32_t fib = fibonacci(n);
    uint32_t prod = x * y;         /* mul  */
    uint32_t quot = big / d;       /* divu */
    bubble_sort(data, 8);
    uint32_t cycles = read_cycles() - c0, instret = read_instret() - i0;

    print_str("fib(30)      = "); print_dec(fib);  print_str("\n");
    print_str("123 * 456    = "); print_dec(prod); print_str("\n");
    print_str("100000 / 7   = "); print_dec(quot); print_str("\n");
    print_str("sorted       =");
    for (int i = 0; i < 8; i++) {
        print_str(" ");
        if (data[i] < 0) { print_str("-"); print_dec((uint32_t)(-data[i])); }
        else             { print_dec((uint32_t)data[i]); }
    }
    print_str("\n");

    print_str("address of data[] = "); print_hex((uint32_t)(uintptr_t)data); print_str(" (stack)\n");

    /* blink a pattern on the LEDs (visible in the SoC testbench) */
    for (uint32_t i = 0; i < 8; i++) platform_leds(1u << i);
    platform_leds(0);

    print_str("compute instructions = "); print_dec(instret); print_str("\n");
    print_str("compute cycles       = "); print_dec(cycles);  print_str("\n");
    print_str("CPI x100             = "); print_dec(instret ? cycles * 100u / instret : 0); print_str("\n");

    print_str("bye\n");
    return 0;   /* exit code 0 = success */
}
