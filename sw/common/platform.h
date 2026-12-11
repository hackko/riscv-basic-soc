/*
 * platform.h - the only part of the program that knows where it is running.
 *
 * The same C program runs on two "platforms":
 *   - PLATFORM_SOC   : our Verilog SoC in Verilator (UART and exit are MMIO registers)
 *   - PLATFORM_SPIKE : the Spike ISA simulator (output and exit go through HTIF "tohost")
 *
 * This is how real firmware is written: a small board-support layer, and portable code on top.
 */
#ifndef PLATFORM_H
#define PLATFORM_H

#include <stdint.h>

void platform_putc(char c);
void platform_leds(uint32_t value);           /* no-op on Spike */
void platform_exit(int code) __attribute__((noreturn));

/* Small printing helpers built on platform_putc (no C library needed). */
void print_str(const char *s);
void print_dec(uint32_t v);
void print_hex(uint32_t v);

/* RISC-V performance counters (Zicntr). */
static inline uint32_t read_cycles(void) {
    uint32_t v; __asm__ volatile("csrr %0, cycle" : "=r"(v)); return v;
}
static inline uint32_t read_instret(void) {
    uint32_t v; __asm__ volatile("csrr %0, instret" : "=r"(v)); return v;
}

#endif
