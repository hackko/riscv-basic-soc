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

    // ------------------------------------------------------------------
    // Optional bus log (+buslog): one line per completed bus access
    //    [bus] <cycle> <F|L|S> <address> <data>      F=instruction fetch, L=load, S=store
    //    <cycle> counts clock edges since time 0 (the same number tb.cpp prints).
    // ------------------------------------------------------------------
    logic [63:0] cyc = 0;
    logic        buslog;
    initial buslog = $test$plusargs("buslog");
    always_ff @(posedge clk) begin
        cyc <= cyc + 1;
        if (buslog && resetn && mem_valid && mem_ready)
            $display("[bus] %0d %s %08x %08x", cyc,
                     mem_instr ? "F" : (|mem_wstrb ? "S" : "L"), mem_addr,
                     |mem_wstrb ? mem_wdata : mem_rdata);
    end

    // ------------------------------------------------------------------
    // Optional per-cycle view of the core's internal state (+statelog[=N] shows the first N cycles, default 60)
    //    [st] <cycle> <state> valid=<mem_valid> ready=<mem_ready> addr=<mem_addr>
    // ------------------------------------------------------------------
    int statelog_n;
    initial begin
        statelog_n = 0;
        if ($test$plusargs("statelog")) statelog_n = 60;
        void'($value$plusargs("statelog=%d", statelog_n));
    end
    function automatic string state_name(input logic [7:0] st);
        case (st)
            8'b10000000: return "trap  ";
            8'b01000000: return "fetch ";
            8'b00100000: return "ld_rs1";
            8'b00010000: return "ld_rs2";
            8'b00001000: return "exec  ";
            8'b00000100: return "shift ";
            8'b00000010: return "stmem ";
            8'b00000001: return "ldmem ";
            default:     return "?     ";
        endcase
    endfunction
    always_ff @(posedge clk)
        if (resetn && cyc < 64'(statelog_n))
            $display("[st] %0d %s valid=%0d ready=%0d addr=%08x", cyc, state_name(cpu.cpu_state),
                     mem_valid, mem_ready, mem_addr);
endmodule
