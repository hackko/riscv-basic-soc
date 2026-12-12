// basic_soc_xtor.sv - the same SoC as basic_soc.sv, but the RAM and the peripherals are answered
// by a memory-responder transactor with configurable latency (see mem_responder_xtor.sv).
module basic_soc_xtor #(
    parameter int LAT = 1,
    parameter int JIT = 0
) (
    input  logic        clk,
    input  logic        resetn,
    output logic        trap,
    output logic        exit_valid,
    output logic [31:0] exit_code,
    output logic [7:0]  leds,
    output logic        leds_changed,
    output logic [31:0] n_req, n_fetch, wait_total, lat_max
);
    logic        mem_valid, mem_instr, mem_ready;
    logic [31:0] mem_addr, mem_wdata, mem_rdata;
    logic [3:0]  mem_wstrb;

    /* verilator lint_off PINCONNECTEMPTY */
    picorv32 #(
        .ENABLE_COUNTERS (1), .ENABLE_MUL (1), .ENABLE_DIV (1), .BARREL_SHIFTER (1),
        .COMPRESSED_ISA  (0), .PROGADDR_RESET (32'h8000_0000), .STACKADDR (32'h8001_0000)
    ) cpu (
        .clk(clk), .resetn(resetn), .trap(trap),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_ready(mem_ready),
        .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb), .mem_rdata(mem_rdata),
        .mem_la_read(), .mem_la_write(), .mem_la_addr(), .mem_la_wdata(), .mem_la_wstrb(),
        .pcpi_valid(), .pcpi_insn(), .pcpi_rs1(), .pcpi_rs2(),
        .pcpi_wr(1'b0), .pcpi_rd(32'h0), .pcpi_wait(1'b0), .pcpi_ready(1'b0),
        .irq(32'h0), .eoi(), .trace_valid(), .trace_data()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    mem_responder_xtor #(.LAT(LAT), .JIT(JIT)) mem (.*);
endmodule
