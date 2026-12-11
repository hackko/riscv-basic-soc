/* platform.c - board support for the SoC and for Spike. See platform.h. */
#include "platform.h"

#if defined(PLATFORM_SOC)
/* ---------------- Our Verilog SoC: memory-mapped registers ---------------- */
#define UART_TX   (*(volatile uint32_t *)0x10000000u)
#define SIM_EXIT  (*(volatile uint32_t *)0x10000004u)
#define LEDS      (*(volatile uint32_t *)0x10000008u)

void platform_putc(char c)       { UART_TX = (uint32_t)(uint8_t)c; }
void platform_leds(uint32_t v)   { LEDS = v; }
void platform_exit(int code)     { SIM_EXIT = (uint32_t)code; for (;;) {} }

#elif defined(PLATFORM_SPIKE)
/* ---------------- Spike: HTIF ("host-target interface") ----------------
 * Spike watches the 64-bit variables `tohost` / `fromhost` (found by symbol name in the ELF).
 *   tohost = (code << 1) | 1         -> simulation ends with exit code `code`
 *   tohost = &magic_mem (even value)  -> run a system call on the host (here: write)
 */
volatile uint64_t tohost   __attribute__((section(".tohost"), aligned(64)));
volatile uint64_t fromhost __attribute__((section(".tohost"), aligned(64)));

static volatile uint64_t magic_mem[8] __attribute__((aligned(64)));

#define SYS_write 64

static void htif_syscall(uint64_t n, uint64_t a0, uint64_t a1, uint64_t a2) {
    magic_mem[0] = n; magic_mem[1] = a0; magic_mem[2] = a1; magic_mem[3] = a2;
    __sync_synchronize();
    tohost = (uintptr_t)magic_mem;     /* ask the host to run the call */
    while (fromhost == 0) { }          /* wait for the host to answer */
    fromhost = 0;
    __sync_synchronize();
}

void platform_putc(char c) {
    static char ch;
    ch = c;
    htif_syscall(SYS_write, 1 /* stdout */, (uintptr_t)&ch, 1);
}
void platform_leds(uint32_t v)   { (void)v; }
void platform_exit(int code)     { tohost = ((uint64_t)code << 1) | 1; for (;;) {} }

#else
#error "define PLATFORM_SOC or PLATFORM_SPIKE"
#endif

/* ---------------- tiny printf replacements ---------------- */
void print_str(const char *s) { while (*s) platform_putc(*s++); }

void print_dec(uint32_t v) {
    char buf[11]; int i = 0;
    if (v == 0) { platform_putc('0'); return; }
    while (v) { buf[i++] = (char)('0' + v % 10); v /= 10; }
    while (i--) platform_putc(buf[i]);
}

void print_hex(uint32_t v) {
    print_str("0x");
    for (int s = 28; s >= 0; s -= 4) platform_putc("0123456789abcdef"[(v >> s) & 0xF]);
}
