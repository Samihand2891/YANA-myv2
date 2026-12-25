// Self-checking testbench for reservoir_lif_neuron.
//
//   iverilog -g2012 -o sim reservoir_lif_neuron.sv tb_reservoir_lif_neuron.sv && vvp sim
//
// Options (add to the iverilog command):
//   -DHANDSHAKE_ONLY  reset + backpressure only, no arithmetic checks (Checkpoint 1)
`timescale 1ns/1ps

module tb_reservoir_lif_neuron;
    localparam int ID_WIDTH = 10, STATE_WIDTH = 20, TICK_WIDTH = 16, FRAC_BITS = 10;

    // Must match the DUT and your software model
    localparam longint MEMBRANE_DECAY = 896;              // 0.875
    localparam longint CURRENT_GAIN   = 384;              // 0.375
    localparam longint THRESHOLD      = 1 << FRAC_BITS;   // 1.0, spike when V >= THRESHOLD
    localparam longint V_RESET        = 0;
    localparam longint STATE_MAX      = (64'sd1 <<< (STATE_WIDTH-1)) - 1;
    localparam longint STATE_MIN      = -STATE_MAX - 1;

    logic clk = 0, rst;
    logic in_valid, in_ready, out_valid, out_ready, out_spike;
    logic [ID_WIDTH-1:0] in_id, out_id;
    logic signed [STATE_WIDTH-1:0] in_v, in_i, in_j, out_v, out_i;
    logic [TICK_WIDTH-1:0] in_tick, in_refr, out_refr;
    logic [FRAC_BITS:0] syn_decay;

    int checks = 0, errors = 0;

    always #5 clk = ~clk;

    reservoir_lif_neuron #(
        .ID_WIDTH(ID_WIDTH), .STATE_WIDTH(STATE_WIDTH),
        .TICK_WIDTH(TICK_WIDTH), .FRAC_BITS(FRAC_BITS)
    ) dut (
        .clk_i(clk), .rst_i(rst),
        .in_valid_i(in_valid), .in_ready_o(in_ready), .in_id_i(in_id),
        .in_membrane_i(in_v), .in_current_i(in_i), .in_weight_sum_i(in_j),
        .in_tick_i(in_tick), .in_refractory_until_i(in_refr), .syn_decay_i(syn_decay),
        .out_valid_o(out_valid), .out_ready_i(out_ready), .out_id_o(out_id),
        .out_membrane_o(out_v), .out_current_o(out_i),
        .out_refractory_until_o(out_refr), .out_spike_o(out_spike)
    );

    task automatic check(input string name, input longint got, input longint exp);
        checks++;
        if (got !== exp) begin
            errors++;
            $display("FAIL t=%0t  %s: got %0d, expected %0d", $time, name, got, exp);
        end
    endtask

    function automatic longint sat(input longint x);
        if (x > STATE_MAX) return STATE_MAX;
        if (x < STATE_MIN) return STATE_MIN;
        return x;
    endfunction

    // Reference model: current first, then membrane using the NEW current.
    // >>> rounds toward minus infinity, like the RTL.
    task automatic model(input longint v, i, j, decay,
                         input int tick, refr,
                         output longint v_n, i_n, output bit spike, output int refr_n);
        i_n   = sat(((i * decay) >>> FRAC_BITS) + j);
        v_n   = sat((v * MEMBRANE_DECAY + i_n * CURRENT_GAIN) >>> FRAC_BITS);
        spike = 0;
        refr_n = refr;
        if (tick < refr) begin
            v_n = V_RESET;
        end else if (v_n >= THRESHOLD) begin
            spike = 1;
            v_n = V_RESET;
            refr_n = tick + 4;
        end
    endtask

    // Inputs change on the falling edge; outputs are sampled after the rising edge.
    task automatic drive(input int id, input longint v, i, j, decay, input int tick, refr);
        in_id = id; in_v = v; in_i = i; in_j = j; syn_decay = decay;
        in_tick = tick; in_refr = refr;
    endtask

    task automatic send(input int id, input longint v, i, j, decay, input int tick, refr);
        int waited = 0;
        @(negedge clk);
        drive(id, v, i, j, decay, tick, refr);
        in_valid = 1;
        out_ready = 0;
        while (in_ready !== 1'b1) begin
            @(negedge clk);
            if (++waited > 20) $fatal(1, "in_ready_o never went high");
        end
        @(posedge clk); #1;
        check("out_valid after accept", out_valid, 1);
        @(negedge clk);
        in_valid = 0;
    endtask

    task automatic consume();
        @(negedge clk);
        out_ready = 1;
        @(posedge clk); #1;
        check("out_valid after consume", out_valid, 0);
        @(negedge clk);
        out_ready = 0;
    endtask

    // One transaction checked against the reference model; returns the new state.
    task automatic step(input string name, input int id, input longint v, i, j, decay,
                        input int tick, refr, output longint v_o, i_o, output bit spike_o);
        longint v_e, i_e;
        bit s_e;
        int refr_e;
        model(v, i, j, decay, tick, refr, v_e, i_e, s_e, refr_e);
        send(id, v, i, j, decay, tick, refr);
        check({name, " id"},         out_id,           id);
        check({name, " current"},    $signed(out_i),   i_e);
        check({name, " membrane"},   $signed(out_v),   v_e);
        check({name, " refractory"}, out_refr,         refr_e);
        check({name, " spike"},      out_spike,        s_e);
        v_o = $signed(out_v); i_o = $signed(out_i); spike_o = out_spike;
        consume();
    endtask

    task automatic test_reset();
        rst = 1; in_valid = 1; out_ready = 0;
        drive(5, 100, 200, 300, 896, 1, 7);
        repeat (3) @(posedge clk);
        #1;
        check("reset in_ready",   in_ready,  0);
        check("reset out_valid",  out_valid, 0);
        check("reset out_id",     out_id,    0);
        check("reset membrane",   out_v,     0);
        check("reset current",    out_i,     0);
        check("reset refractory", out_refr,  0);
        check("reset spike",      out_spike, 0);
        @(negedge clk);
        rst = 0; in_valid = 0;
    endtask

    task automatic test_backpressure();
        logic [ID_WIDTH-1:0] s_id;
        logic signed [STATE_WIDTH-1:0] s_v, s_i;
        logic [TICK_WIDTH-1:0] s_refr;
        logic s_spike;

        send(11, 100, 200, 50, 896, 3, 9);
        s_id = out_id; s_v = out_v; s_i = out_i; s_refr = out_refr; s_spike = out_spike;

        // Change the bus with valid low while the sink stalls.
        for (int k = 0; k < 8; k++) begin
            @(negedge clk);
            drive(100 + k, 10 * k, -20 * k, 30 * k, 512, k, 40 + k);
            in_valid = 0; out_ready = 0;
            @(posedge clk); #1;
            check("stall in_ready",   in_ready,  0);
            check("stall out_valid",  out_valid, 1);
            check("stall id",         out_id,    s_id);
            check("stall membrane",   out_v,     s_v);
            check("stall current",    out_i,     s_i);
            check("stall refractory", out_refr,  s_refr);
            check("stall spike",      out_spike, s_spike);
        end

        // Release: the old result leaves, then the waiting input is accepted.
        @(negedge clk);
        drive(222, 0, 0, 0, 896, 4, 12);
        in_valid = 1;
        out_ready = 1;
        @(posedge clk); #1;
        check("release out_valid", out_valid, 0);
        check("release in_ready",  in_ready,  1);
        @(posedge clk); #1;
        check("next out_valid", out_valid, 1);
        check("next id",        out_id,    222);
        @(negedge clk);
        in_valid = 0;
        @(posedge clk); #1;
        check("drained", out_valid, 0);
        out_ready = 0;

        // No valid means no transfer.
        repeat (3) @(posedge clk);
        #1;
        check("idle out_valid", out_valid, 0);
    endtask

    task automatic test_current_decay();
        longint v, i;
        bit s;
        //   name               id  V   I      J  decay  tick refr
        step("decay positive",   1, 0,  1000,  0, 896,   1,   0, v, i, s);
        check("decay positive literal", i, 875);
        step("decay negative",   2, 0, -1001,  0, 896,   1,   0, v, i, s);
        check("decay negative literal", i, -876);   // floor, not truncate toward zero
        step("decay zero state", 3, 0,  0,     0, 896,   1,   0, v, i, s);
        step("decay by 0.0",     4, 0,  1000,  0, 0,     1,   0, v, i, s);
        step("decay by 1.0",     5, 0,  1000,  0, 1024,  1,   0, v, i, s);
        check("decay by 1.0 literal", i, 1000);
    endtask

    task automatic test_saturation();
        longint v, i;
        bit s;
        step("sat high", 6, STATE_MAX, STATE_MAX, STATE_MAX, 1024, 1, 0, v, i, s);
        check("sat high current", i, STATE_MAX);
        step("sat low",  7, STATE_MIN, STATE_MIN, STATE_MIN, 1024, 1, 0, v, i, s);
        check("sat low current",  i, STATE_MIN);
        check("sat low membrane", v, STATE_MIN);
    endtask

    task automatic test_spike();
        longint v, i, v1, i1;
        bit s;
        // Tick 0: burst J = 1638 (about 1.6) gives V = 614 (about 0.60)
        step("tick0 burst", 8, 0, 0, 1638, 896, 0, 0, v, i, s);
        check("tick0 membrane literal", v, 614);
        check("tick0 spike literal",    s, 0);
        // Tick 1: J = 0, feed back the previous state
        step("tick1 leftover current", 8, v, i, 0, 896, 1, 0, v1, i1, s);
        check("tick1 spike literal",    s,  1);
        check("tick1 membrane reset",   v1, V_RESET);
        check("tick1 current kept",     i1, 1433);

        // Starting at V = 0, the membrane candidate is floor(0.375 * J).
        // J = 2730 gives 1023, one raw count below threshold.
        step("below threshold", 8, 0, 0, 2730, 768, 0, 0, v1, i1, s);
        check("below threshold membrane", v1, 1023);
        check("below threshold spike", s, 0);

        // J = 2731 gives exactly 1024. Equality should trigger firing.
        step("at threshold", 8, 0, 0, 2731, 768, 0, 0, v1, i1, s);
        check("at threshold spike", s, 1);
        check("at threshold membrane reset", v1, V_RESET);
        check("at threshold current preserved", i1, 2731);
    endtask


    task automatic refractory_period();
    longint membrane ,current , expected_current;
    int expiry =0;

    membrane =0;
    current =0;
    expiry=0;

    for (int tick =10; tick<=14; tick++) begin
        send(8, membrane , current ,3072 , 768 ,tick , expiry);

        case(tick)

        10 : expected_current = 3072;
        11: expected_current = 5376;
        12: expected_current = 7104;
        13: expected_current = 8400;
        14: expected_current = 9372;

        endcase

        check($sformatf("tick %0d current", tick),
              $signed(out_i), expected_current);
        check($sformatf("tick %0d membrane at reset", tick),
              $signed(out_v), V_RESET);
        check($sformatf("tick %0d spike", tick),
              out_spike, (tick == 10 || tick == 14));
        check($sformatf("tick %0d expiry", tick),
              out_refr, (tick == 14 ? 18 : 14));

        // Feed the DUT's returned state into the next biological tick.
        membrane = $signed(out_v);
        current  = $signed(out_i);
        expiry   = out_refr;
        consume();
    end

    
    endtask

    initial begin
        test_reset();
        test_backpressure();
`ifndef HANDSHAKE_ONLY
        test_current_decay();
        test_saturation();
        test_spike();
        refractory_period();
`endif
        if (errors == 0) $display("PASS: %0d checks", checks);
        else             $fatal(1, "FAILED: %0d of %0d checks", errors, checks);
        $finish;
    end

    initial begin
        #100000;
        $fatal(1, "timeout");
    end

    initial begin
    $dumpfile("reservoir_lif.vcd");
    $dumpvars(0, tb_reservoir_lif_neuron);
    end
endmodule
