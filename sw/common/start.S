# start.S - first instructions after reset (both platforms)
#   1. set the stack pointer to the top of RAM
#   2. clear .bss (C expects uninitialized globals to be zero)
#   3. call main()
#   4. report main's return value as the exit code

    .section .text.start
    .global _start
_start:
    la   sp, __stack_top

    la   t0, __bss_start
    la   t1, __bss_end
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:
    call main
    call platform_exit          # a0 already holds main's return value
3:  j    3b
