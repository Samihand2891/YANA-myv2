`timescale 1ns / 1ps

module tb_pingpong_checkpoint1;

    localparam ADDR_WIDTH = 2;  // Four neurons for this checkpoint.
    localparam SUM_WIDTH  = 31;
    localparam RAM_WIDTH  = SUM_WIDTH + 1;
    localparam DEPTH      = 1 << ADDR_WIDTH;

    localparam logic [ADDR_WIDTH-1:0] B = 1;

    logic clk = 0;
    always #5 clk = ~clk;

    logic select_bank = 0;

    // Port A: same interface as Synapse's weight-sum RAM signals.
    logic a_we = 0;
    logic a_re = 0;
    logic [ADDR_WIDTH-1:0] a_waddr = 0;
    logic [ADDR_WIDTH-1:0] a_raddr = 0;
    logic [RAM_WIDTH-1:0] a_din = 0;
    wire  [RAM_WIDTH-1:0] a_dout;

    // Port B: same interface as NeuronWrapper's RAM signals.
    logic b_we = 0;
    logic b_re = 0;
    logic [ADDR_WIDTH-1:0] b_waddr = 0;
    logic [ADDR_WIDTH-1:0] b_raddr = 0;
    logic [SUM_WIDTH-1:0] b_clear_data = 0;
    wire  [RAM_WIDTH-1:0] b_dout;

    wire awake;
    integer checks = 0;
    logic [RAM_WIDTH-1:0] observed;

    DualPortRamSimplePingPong #(
        .VENDOR("generic"),
        .RAM_WIDTH(RAM_WIDTH),
        .RAM_ADDR_BITS(ADDR_WIDTH),
        .INIT_MEM_FILE("")
    ) dut (
        .clk_i(clk),
        .select_i(select_bank),

        // Core: gen_synapse_neuron_signals.weight_sum_port_a_*
        .port_a_we_i(a_we),
        .port_a_waddr_i(a_waddr),
        .port_a_data_in(a_din),
        .port_a_re_i(a_re),
        .port_a_raddr_i(a_raddr),
        .port_a_data_out(a_dout),

        // Core: gen_synapse_neuron_signals.weight_sum_port_b_*
        .port_b_we_i(b_we),
        .port_b_waddr_i(b_waddr),
        .port_b_data_in({b_clear_data, 1'b0}),
        .port_b_re_i(b_re),
        .port_b_raddr_i(b_raddr),
        .port_b_data_out(b_dout),

        .sleep_i(1'b0),
        .awake_o(awake)
    );

    function automatic logic [RAM_WIDTH-1:0] pack_sum(
        input logic signed [SUM_WIDTH-1:0] value
    );
        pack_sum = {value, 1'b1};
    endfunction

    task automatic expect_entry(
        input logic [RAM_WIDTH-1:0] actual,
        input logic [RAM_WIDTH-1:0] expected,
        input string label_text
    );
        if (actual !== expected) begin
            $fatal(1, "%s: expected %h, got %h",
                   label_text, expected, actual);
        end
        checks = checks + 1;
        $display("PASS: %s", label_text);
    endtask

    // Both logical ports target different physical banks.
    // Clear every address in both banks concurrently.
    task automatic initialize_banks;
        for (integer address = 0; address < DEPTH; address++) begin
            @(negedge clk);
            a_we = 1;
            b_we = 1;
            a_waddr = ADDR_WIDTH'(address);
            b_waddr = ADDR_WIDTH'(address);
            a_din = '0;
            b_clear_data = '0;
            @(posedge clk);
            #1;
        end

        @(negedge clk);
        a_we = 0;
        b_we = 0;
    endtask

    task automatic write_a(
        input logic [ADDR_WIDTH-1:0] address,
        input logic [RAM_WIDTH-1:0] entry
    );
        @(negedge clk);
        a_waddr = address;
        a_din = entry;
        a_we = 1;

        @(posedge clk);
        #1;

        @(negedge clk);
        a_we = 0;
    endtask

    task automatic read_a(
        input logic [ADDR_WIDTH-1:0] address,
        output logic [RAM_WIDTH-1:0] entry
    );
        @(negedge clk);
        a_raddr = address;
        a_re = 1;

        // RAM read output updates after this rising edge.
        @(posedge clk);
        #1;
        entry = a_dout;

        @(negedge clk);
        a_re = 0;
    endtask

    task automatic read_b(
        input logic [ADDR_WIDTH-1:0] address,
        output logic [RAM_WIDTH-1:0] entry
    );
        @(negedge clk);
        b_raddr = address;
        b_re = 1;

        @(posedge clk);
        #1;
        entry = b_dout;

        @(negedge clk);
        b_re = 0;
    endtask

    // Models the wrapper's separate read and clear operations.
    // Captures the entry before issuing the clear write.
    task automatic consume_b(
        input logic [ADDR_WIDTH-1:0] address,
        output logic [RAM_WIDTH-1:0] entry
    );
        read_b(address, entry);

        @(negedge clk);
        b_waddr = address;
        b_clear_data = '0;
        b_we = 1;

        @(posedge clk);
        #1;

        @(negedge clk);
        b_we = 0;
    endtask

    task automatic swap_banks;
        @(negedge clk);

        if (a_we || a_re || b_we || b_re)
            $fatal(1, "Attempted bank swap during a RAM transaction");

        select_bank = ~select_bank;

        // Keep one idle clock after the swap.
        @(posedge clk);
        #1;
    endtask

    initial begin
        $dumpfile("pingpong_checkpoint1.vcd");
        $dumpvars(0, tb_pingpong_checkpoint1);

        // The existing RAM has no reset input.
        // Let its sleep/awake bookkeeping settle before initialization.
        repeat (6) @(posedge clk);
        #1;
        if (awake !== 1'b1)
            $fatal(1, "RAM did not become awake");

        initialize_banks();

        // Tick k: A collects into RAM 1; B consumes RAM 0.
        write_a(B, pack_sum(31'sd512));

        read_a(B, observed);
        expect_entry(observed, pack_sum(31'sd512),
                     "collector contains +512");

        consume_b(B, observed);
        expect_entry(observed, '0,
                     "current bank has no same-tick contribution");

        read_a(B, observed);
        expect_entry(observed, pack_sum(31'sd512),
                     "consumer clear leaves collector unchanged");

        // Tick k+1: B now consumes RAM 1.
        swap_banks();

        consume_b(B, observed);
        expect_entry(observed, pack_sum(31'sd512),
                     "next tick receives +512");

        read_b(B, observed);
        expect_entry(observed, '0,
                     "consumed entry is cleared including valid bit");

        // Tick k+2: consume the other previously cleared bank.
        swap_banks();

        consume_b(B, observed);
        expect_entry(observed, '0,
                     "tick k+2 has no stale input");

        // Revisit the bank that held +512.
        swap_banks();

        consume_b(B, observed);
        expect_entry(observed, '0,
                     "old +512 does not reappear on bank reuse");

        // Exercise the opposite collection bank and signed packing.
        write_a(B, pack_sum(-31'sd128));

        read_a(B, observed);
        expect_entry(observed, pack_sum(-31'sd128),
                     "opposite collecting bank stores negative sum");

        read_b(B, observed);
        expect_entry(observed, '0,
                     "negative write is isolated from current bank");

        swap_banks();

        consume_b(B, observed);
        expect_entry(observed, pack_sum(-31'sd128),
                     "negative sum survives bank swap");

        read_b(B, observed);
        expect_entry(observed, '0,
                     "negative entry is cleared");

        $display("PASS: checkpoint 1 completed, %0d checks", checks);
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "Checkpoint 1 timed out");
    end

endmodule