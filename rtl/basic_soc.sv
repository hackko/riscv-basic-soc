// basic_soc.sv - the smallest useful RISC-V system
//
//   PicoRV32 core  --bus-->  RAM 64 KiB at 0x8000_0000 (program + data + stack)
//                    |-->    UART_TX  0x1000_0000  (write a byte -> printed)
//                    |-->    SIM_EXIT 0x1000_0004  (write exit code -> stop)
//                    '-->    LEDS     0x1000_0008  (write 8 bits -> testbench shows them)
//
// The program is loaded into RAM with $readmemh(+firmware=<file.hex>).
// After reset the core starts fetching at 0x8000_0000.

module basic_soc (
    input  logic        clk,
    input  logic        resetn,
    output logic        trap,
    output logic        exit_valid,
    output logic [31:0] exit_code,
    output logic [7:0]  leds,
    output logic        leds_changed
);
    localparam int          RAM_WORDS = 16384;           // 64 KiB
    localparam logic [31:0] RAM_BASE  = 32'h8000_0000;

    // ------------------------------------------------------------------
    // 1. The CPU: PicoRV32 with a simple "native" memory interface
    //    mem_valid=1 means "I want to read or write"; we answer with mem_ready=1.
    // ------------------------------------------------------------------
    logic        mem_valid, mem_instr, mem_ready;
    logic [31:0] mem_addr, mem_wdata, mem_rdata;
    logic [3:0]  mem_wstrb;   // which bytes to write; 0000 means a read

    /* verilator lint_off PINCONNECTEMPTY */
    picorv32 #(
        .ENABLE_COUNTERS (1),            // rdcycle / rdinstret
        .ENABLE_MUL      (1),            // "M" extension
        .ENABLE_DIV      (1),
        .BARREL_SHIFTER  (1),
        .COMPRESSED_ISA  (0),
        .PROGADDR_RESET  (32'h8000_0000),// first instruction address
        .STACKADDR       (32'h8001_0000) // initial sp = top of RAM
    ) cpu (
        .clk(clk), .resetn(resetn), .trap(trap),
        .mem_valid(mem_valid), .mem_instr(mem_instr), .mem_ready(mem_ready),
        .mem_addr(mem_addr), .mem_wdata(mem_wdata), .mem_wstrb(mem_wstrb),
        .mem_rdata(mem_rdata),
        .mem_la_read(), .mem_la_write(), .mem_la_addr(), .mem_la_wdata(), .mem_la_wstrb(),
        .pcpi_valid(), .pcpi_insn(), .pcpi_rs1(), .pcpi_rs2(),
        .pcpi_wr(1'b0), .pcpi_rd(32'h0), .pcpi_wait(1'b0), .pcpi_ready(1'b0),
        .irq(32'h0), .eoi(), .trace_valid(), .trace_data()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    // ------------------------------------------------------------------
    // 2. RAM, loaded from a hex file before the simulation starts
    // ------------------------------------------------------------------
    logic [31:0] ram [0:RAM_WORDS-1];
    initial begin
        string fw;
        if ($value$plusargs("firmware=%s", fw)) begin
            $readmemh(fw, ram);
            $display("[soc] loaded %s", fw);
        end else begin
            $display("[soc] ERROR: pass +firmware=<file.hex>");
            $finish;
        end
    end

    // ------------------------------------------------------------------
    // 3. Address decoder: which device does this address belong to?
    // ------------------------------------------------------------------
    logic is_ram, is_uart, is_exit, is_leds;
    always_comb begin
        is_ram  = (mem_addr >= RAM_BASE) && (mem_addr < RAM_BASE + 4 * RAM_WORDS);
        is_uart = (mem_addr == 32'h1000_0000);
        is_exit = (mem_addr == 32'h1000_0004);
        is_leds = (mem_addr == 32'h1000_0008);
    end

    logic [13:0] idx;
    assign idx = mem_addr[15:2];

    // ------------------------------------------------------------------
    // 4. Bus responder: every access takes one cycle
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!resetn) begin
            mem_ready <= 0; mem_rdata <= 0;
            exit_valid <= 0; exit_code <= 0;
            leds <= 0; leds_changed <= 0;
        end else begin
            mem_ready    <= 0;
            leds_changed <= 0;
            if (mem_valid && !mem_ready) begin
                mem_ready <= 1;
                mem_rdata <= 0;
                if (is_ram) begin
                    mem_rdata <= ram[idx];
                    if (mem_wstrb[0]) ram[idx][ 7: 0] <= mem_wdata[ 7: 0];
                    if (mem_wstrb[1]) ram[idx][15: 8] <= mem_wdata[15: 8];
                    if (mem_wstrb[2]) ram[idx][23:16] <= mem_wdata[23:16];
                    if (mem_wstrb[3]) ram[idx][31:24] <= mem_wdata[31:24];
                end else if (is_uart && |mem_wstrb) begin
                    $write("%c", mem_wdata[7:0]);
                    $fflush();
                end else if (is_exit && |mem_wstrb) begin
                    exit_valid <= 1;
                    exit_code  <= mem_wdata;
                end else if (is_leds && |mem_wstrb) begin
                    leds <= mem_wdata[7:0];
                    leds_changed <= 1;
                end else if (!is_uart && !is_exit && !is_leds) begin
                    $display("[soc] BUS ERROR: %s 0x%08x (pc fetch=%0d)",
                             |mem_wstrb ? "write" : "read", mem_addr, mem_instr);
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // 5. Optional bus log (+buslog): one line per completed bus access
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
    // 6. Optional per-cycle view of the core's internal state (+statelog[=N] shows the first N cycles, default 60)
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
