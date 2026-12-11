# asm_hello.S - "hello" in pure RISC-V assembly, no C at all (SoC only).
# Read it next to docs/GUIA.md, section "Programa en ensamblador".

    .section .text.start
    .global _start
_start:
    li   t0, 0x10000000        # t0 = UART_TX address
    la   t1, message           # t1 = pointer to the string

print_loop:
    lbu  t2, 0(t1)             # t2 = *t1 (load one byte, zero-extended)
    beqz t2, blink             # end of string? (byte == 0)
    sw   t2, 0(t0)             # write the character to the UART
    addi t1, t1, 1             # next character
    j    print_loop

blink:
    li   t0, 0x10000008        # t0 = LEDS address
    li   t3, 1                 # pattern: one LED on
    li   t4, 0x100             # stop after LED 7
blink_loop:
    sw   t3, 0(t0)             # show pattern
    slli t3, t3, 1             # move the LED one position to the left
    bne  t3, t4, blink_loop

    li   t0, 0x10000004        # t0 = SIM_EXIT address
    li   a0, 0                 # exit code 0
    sw   a0, 0(t0)             # tell the testbench we are done
done:
    j    done

    .section .rodata
message:
    .string "Hello from pure RISC-V assembly!\n"
