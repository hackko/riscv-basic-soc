// mem_responder_xtor.sv - a MEMORY RESPONDER transactor for the PicoRV32 native bus.
//
// The core is the INITIATOR (it raises mem_valid). This block is the TARGET: it accepts the request,
// waits a configurable number of cycles, performs the access on its RAM array, and answers
// with mem_ready + mem_rdata.   Same idea as a memory model inside an emulator.
//
//   LAT  : base latency in cycles, from "request accepted" to "mem_ready"   (LAT=1 -> like the plain SoC)
//   JIT  : jitter mask. Each RAM access waits LAT + (random & JIT) cycles. JIT=0 -> fixed latency.
//          (a 16-bit LFSR gives the random bits: same sequence every run, so runs are repeatable)
//   Peripherals (UART/EXIT/LEDS) always answer in 1 cycle: only the RAM is "slow".
//
// Statistics (the "tracker" part), readable by software/testbench:
//   n_req, n_fetch  : number of RAM accesses / how many were instruction fetches
//   wait_total      : sum of the latencies chosen        -> average = wait_total / n_req
//   lat_max         : longest latency seen
module mem_responder_xtor #(
    parameter int          LAT       = 1,
    parameter int          JIT       = 0,
    parameter int          RAM_WORDS = 16384,
    parameter logic [31:0] RAM_BASE  = 32'h8000_0000
) (
    input  logic        clk, resetn,
    // PicoRV32 native memory interface (we are the target)
    input  logic        mem_valid, mem_instr,
    output logic        mem_ready,
    input  logic [31:0] mem_addr, mem_wdata,
    input  logic [3:0]  mem_wstrb,
    output logic [31:0] mem_rdata,
    // side effects of the peripherals
    output logic        exit_valid,
    output logic [31:0] exit_code,
    output logic [7:0]  leds,
    output logic        leds_changed,
    // tracker / statistics
    output logic [31:0] n_req, n_fetch, wait_total, lat_max
);
    // ---- RAM, loaded with the firmware (software "backdoor": no bus traffic involved) ----
    logic [31:0] ram [0:RAM_WORDS-1];
    initial begin
        string fw;
        if ($value$plusargs("firmware=%s", fw)) begin
            $readmemh(fw, ram);
            $display("[xtor] loaded %s  (LAT=%0d JIT=%0d)", fw, LAT, JIT);
        end else begin
            $display("[xtor] ERROR: pass +firmware=<file.hex>");
            $finish;
        end
    end

    // ---- address decode ----
    logic is_ram, is_uart, is_exit, is_leds;
    always_comb begin
        is_ram  = (mem_addr >= RAM_BASE) && (mem_addr < RAM_BASE + 4 * RAM_WORDS);
        is_uart = (mem_addr == 32'h1000_0000);
        is_exit = (mem_addr == 32'h1000_0004);
        is_leds = (mem_addr == 32'h1000_0008);
    end
    logic [13:0] idx;
    assign idx = mem_addr[15:2];

    // ---- pseudo-random jitter ----
    logic [15:0] lfsr;
    wire  [31:0] lat_now = LAT + (32'(lfsr) & JIT);          // latency chosen for the NEXT RAM access

    // ---- the responder FSM ----
    logic        busy;
    logic [31:0] cnt;
    logic        trace_on;
    initial trace_on = $test$plusargs("xtrace");

    task automatic do_access();                                // the real read/write on the RAM array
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
        end else begin
            $display("[xtor] BUS ERROR: %s 0x%08x", |mem_wstrb ? "write" : "read", mem_addr);
        end
        mem_ready <= 1;
    endtask

    always_ff @(posedge clk) begin
        if (!resetn) begin
            mem_ready <= 0; mem_rdata <= 0; busy <= 0; cnt <= 0; lfsr <= 16'hACE1;
            exit_valid <= 0; exit_code <= 0; leds <= 0; leds_changed <= 0;
            n_req <= 0; n_fetch <= 0; wait_total <= 0; lat_max <= 0;
        end else begin
            mem_ready    <= 0;
            leds_changed <= 0;
            lfsr <= {lfsr[14:0], lfsr[15] ^ lfsr[13] ^ lfsr[12] ^ lfsr[10]};

            if (busy) begin                                    // waiting: count down, then answer
                if (cnt == 1) begin busy <= 0; do_access(); end
                else cnt <= cnt - 1;
            end else if (mem_valid && !mem_ready) begin        // a new request arrives
                if (is_ram) begin
                    n_req <= n_req + 1;
                    n_fetch <= n_fetch + (mem_instr ? 1 : 0);
                    wait_total <= wait_total + lat_now;
                    if (lat_now > lat_max) lat_max <= lat_now;
                    if (trace_on && n_req < 12)
                        $display("[xtor] req#%0d %s addr=0x%08x -> latency %0d",
                                 n_req, mem_instr ? "fetch" : (|mem_wstrb ? "store" : "load "), mem_addr, lat_now);
                    if (lat_now <= 1) do_access();
                    else begin busy <= 1; cnt <= lat_now - 1; end
                end else begin
                    do_access();                               // peripherals: always 1 cycle
                end
            end
        end
    end
endmodule
