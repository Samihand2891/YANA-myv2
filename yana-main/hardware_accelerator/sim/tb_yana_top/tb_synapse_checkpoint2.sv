`timescale 1ns / 1ps
`include "global_params.vh"

module tb_synapse_checkpoint2;
    localparam int ADDR_W = CORE_WEIGHT_SUM_RAM_ADDR_WIDTH_G;
    localparam int SUM_W  = WEIGHT_SUM_WIDTH_G;
    localparam int ENTRY_W = CORE_WEIGHT_SUM_RAM_DATA_WIDTH_G;
    localparam int WEIGHT_ID_W = CORE_WEIGHT_ID_WIDTH_G;
    localparam int PACKED_WEIGHT_W = CORE_WEIGHT_RAM_DATA_WIDTH_G;

    localparam logic [ADDR_W-1:0] B = ADDR_W'(1);

    // Uram selects lane 0 from the low bits of a packed word.
    localparam logic [WEIGHT_WIDTH_G-1:0] WEIGHT_0 = 18'sd512;
    localparam logic [WEIGHT_WIDTH_G-1:0] WEIGHT_1 = -18'sd128;
    localparam logic [PACKED_WEIGHT_W-1:0] WEIGHT_WORD = {
        {(PACKED_WEIGHT_W - 2*WEIGHT_WIDTH_G){1'b0}},
        WEIGHT_1, WEIGHT_0
    };

    logic clk = 0;
    always #5 clk = ~clk;

    logic rst = 1;
    logic enable = 0;
    logic init = 0;
    logic done;
    logic spike_valid = 0;
    logic spike_ready;
    logic [CORE_EVENT_WIDTH_G-1:0] spike_data = '0;
    logic weight_we = 0;

    logic select_bank = 0;
    logic a_we, a_re;
    logic [ADDR_W-1:0] a_waddr, a_raddr;
    logic [ENTRY_W-1:0] a_din, a_dout;

    logic b_we = 0;
    logic b_re = 0;
    logic [ENTRY_W-1:0] b_dout;

    Synapse #(
        .VENDOR("GENERIC"),
        .WEIGHT_RAM_INIT_FILE("")
    ) dut_synapse (
        .clk_i(clk),
        .rst_i(rst),
        .enable_i(enable),
        .init_i(init),
        .done_o(done),

        .spike_in_ready_o(spike_ready),
        .spike_in_valid_i(spike_valid),
        .spike_in_data_i(spike_data),

        .hot_neuron_out_ready_i(1'b1),
        .hot_neuron_out_valid_o(),
        .hot_neuron_out_data_o(),

        .weight_sum_ram_we_o(a_we),
        .weight_sum_ram_waddr_o(a_waddr),
        .weight_sum_ram_data_o(a_din),
        .weight_sum_ram_re_o(a_re),
        .weight_sum_ram_raddr_o(a_raddr),
        .weight_sum_ram_data_i(a_dout),

        .weight_ram_we_i(weight_we),
        .weight_ram_addr_i('0),
        .weight_ram_data_i(WEIGHT_WORD)
    );

    DualPortRamSimplePingPong #(
        .VENDOR("GENERIC"),
        .RAM_WIDTH(ENTRY_W),
        .RAM_ADDR_BITS(ADDR_W),
        .INIT_MEM_FILE("")
    ) dut_banks (
        .clk_i(clk),
        .select_i(select_bank),

        .port_a_we_i(a_we),
        .port_a_waddr_i(a_waddr),
        .port_a_data_in(a_din),
        .port_a_re_i(a_re),
        .port_a_raddr_i(a_raddr),
        .port_a_data_out(a_dout),

        .port_b_we_i(b_we),
        .port_b_waddr_i(B),
        .port_b_data_in({ENTRY_W{1'b0}}),
        .port_b_re_i(b_re),
        .port_b_raddr_i(B),
        .port_b_data_out(b_dout),

        .sleep_i(1'b0),
        .awake_o()
    );

    // All stimulus tasks drive on a falling edge or return on one.
    // RAM reads and ready/valid handshakes occur at rising edges.
    task automatic clear_both_banks;
        // B is the only address this test uses. Clear it in each bank.
        select_bank = 0;
        b_we = 1;
        @(negedge clk);
        b_we = 0;

        select_bank = 1;
        @(negedge clk);
        b_we = 1;
        @(negedge clk);
        b_we = 0;
        select_bank = 0;
    endtask

    task automatic send_event(
        input logic [WEIGHT_ID_W-1:0] weight_id,
        input bit require_next_edge
    );
        // Core event data packs the weight ID above the neuron ID.
        spike_data = {weight_id, B};
        spike_valid = 1;

        @(posedge clk);
        if (require_next_edge && spike_ready !== 1'b1)
            $fatal(1, "Second event was not accepted on consecutive edge");

        while (spike_ready !== 1'b1)
            @(posedge clk);

        @(negedge clk);
        spike_valid = 0;
    endtask

    task automatic drain_synapse;
        while (done !== 1'b1)
            @(negedge clk);

        if (a_we !== 1'b0 || a_re !== 1'b0)
            $fatal(1, "Synapse reported done with an active RAM operation");
    endtask

    task automatic expect_port_b(
        input logic [ENTRY_W-1:0] expected,
        input string label_text
    );
        b_re = 1;
        @(posedge clk);
        #1;
        if (b_dout !== expected)
            $fatal(1, "%s: expected %h, got %h",
                   label_text, expected, b_dout);
        @(negedge clk);
        b_re = 0;
    endtask

    task automatic run_case(
        input string label_text,
        input bit two_events,
        input bit consecutive,
        input logic signed [SUM_W-1:0] expected_sum
    );
        clear_both_banks();

        send_event(WEIGHT_ID_W'(0), 0);
        if (two_events) begin
            if (!consecutive)
                drain_synapse();
            send_event(WEIGHT_ID_W'(1), consecutive);
        end
        drain_synapse();

        // B still reads the current bank before the swap.
        expect_port_b('0, "current bank stays empty");

        // No RAM operation crosses this role change.
        select_bank = ~select_bank;
        @(negedge clk);
        expect_port_b({expected_sum, 1'b1}, label_text);

        $display("PASS: %s", label_text);
    endtask

    initial begin
        $dumpfile("synapse_checkpoint2.vcd");
        $dumpvars(0, tb_synapse_checkpoint2);

        repeat (4) @(negedge clk);
        rst = 0;

        // Weight IDs 0 and 1 are lanes 0 and 1 of RAM word 0.
        init = 1;
        @(negedge clk);
        weight_we = 1;
        @(negedge clk);
        weight_we = 0;
        init = 0;
        @(negedge clk);
        enable = 1;

        run_case("single event gives 512", 0, 0, SUM_W'(512));
        run_case("spaced events give 384", 1, 0, SUM_W'(384));
        run_case("consecutive events give 384", 1, 1, SUM_W'(384));

        $display("PASS: checkpoint 2 completed");
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "Checkpoint 2 timed out");
    end
endmodule