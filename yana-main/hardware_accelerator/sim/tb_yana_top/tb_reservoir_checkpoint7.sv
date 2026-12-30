`timescale 1ns/1ps
`include "global_params.vh"

module tb_reservoir_checkpoint7;
  localparam int NEURONS = 3, A = 0, B = 1, C = 2, EVENTS = 4;
  localparam int ID_W = CORE_NEURON_ID_WIDTH_G;
  localparam int ENTRY_W = CORE_WEIGHT_SUM_RAM_DATA_WIDTH_G;
  localparam int EVENT_W = CORE_EVENT_WIDTH_G;
  localparam int ROUTE_W = CORE_ROUTE_WIDTH_G;
  localparam int ROUTE_ADDR_W = CORE_ROUTES_RAM_ADDR_WIDTH_G;
  localparam int DEST [EVENTS] = '{B, C, B, B};
  localparam int WEIGHT [EVENTS] = '{512, 256, -128, 64};

  logic clk = 0;
  always #5 clk = ~clk;
  logic rst = 1, enable = 0, start = 0;
  logic ready, scan_busy, scan_done, core_done, packet_valid;
  logic [TIMESTEP_WIDTH_G-1:0] tick = 0;
  wire bank = dut.gen_ts_det_toggle.ts_det_toggle_d;
  wire [EVENT_W-1:0] queued_event = dut.gen_full_core_signals.event_internal_data;
  wire [EVENT_W-1:0] synapse_event =
      dut.gen_synapse_neuron_signals.syn_input_fifo_out_data;

  int tick_input [NEURONS];
  int expected_current [NEURONS];
  int next_sum [NEURONS];
  int commits;
  logic [NEURONS-1:0] read_seen, spike_seen;
  logic [EVENTS-1:0] feedback_seen, accepted_seen;
  int stalled_cycles;

  Core #(
    .CORE_TYPE("FULL"), .VENDOR("GENERIC"),
    .RESERVOIR_MODE(1'b1), .RESERVOIR_NEURON_COUNT(NEURONS)
  ) dut (
    .clk_i(clk), .rst_i(rst), .enable_i(enable), .timestep_i(tick),
    .init_i(1'b0), .core_done_o(core_done), .core_idle_o(),
    .packet_in_ready_o(), .packet_in_valid_i(1'b0), .packet_in_data_i('0),
    .packet_out_ready_i(1'b1), .packet_out_valid_o(packet_valid),
    .packet_out_data_o(),
    .scan_start_valid_i(start), .scan_start_ready_o(ready),
    .scan_busy_o(scan_busy), .scan_done_o(scan_done)
  );

  function automatic logic [ENTRY_W-1:0] pack_sum(input int value);
    return {WEIGHT_SUM_WIDTH_G'(value), (value != 0)};
  endfunction

  task automatic record_event(input logic [EVENT_W-1:0] payload,
                              input string stage_name,
                              ref logic [EVENTS-1:0] seen);
    int weight_id;
    weight_id = int'(payload[EVENT_W-1:ID_W]);
    if (tick != 1 || weight_id >= EVENTS)
      $fatal(1, "Tick %0d %s: unexpected event %h", tick, stage_name, payload);
    if (seen[weight_id] || payload[ID_W-1:0] !== ID_W'(DEST[weight_id]))
      $fatal(1, "%s: duplicate or misrouted event %h", stage_name, payload);
    seen[weight_id] = 1;
  endtask

  always @(posedge clk) begin : check_reads
    int id;
    if (!rst && enable && dut.gen_synapse_neuron_signals.weight_sum_port_b_re) begin
      id = int'(dut.gen_synapse_neuron_signals.weight_sum_port_b_raddr);
      if (id >= NEURONS || read_seen[id])
        $fatal(1, "Tick %0d: unexpected RAM read ID %0d", tick, id);
      #1;
      if (dut.gen_synapse_neuron_signals.weight_sum_port_b_data_out !== pack_sum(tick_input[id]))
        $fatal(1, "Tick %0d ID %0d: expected input %0d, got packed %h", tick, id,
               tick_input[id], dut.gen_synapse_neuron_signals.weight_sum_port_b_data_out);
      read_seen[id] = 1;
    end
  end

  always @(posedge clk) begin : check_events
    int id;
    if (!rst && enable) begin
      if (packet_valid)
        $fatal(1, "Local route emitted an off-core packet");

      if (dut.gen_neuron.wrapper_commit) begin
        if (commits >= NEURONS || dut.gen_neuron.wrapper_commit_id !== ID_W'(commits))
          $fatal(1, "Tick %0d: unexpected commit ID", tick);
        if (dut.gen_neuron.u_neuron_wrapper.reservoir_current_out !==
            NEURON_STATE_WIDTH_G'(expected_current[commits]))
          $fatal(1, "Tick %0d ID %0d: expected current %0d, got %0d", tick, commits,
                 expected_current[commits],
                 $signed(dut.gen_neuron.u_neuron_wrapper.reservoir_current_out));
        commits++;
      end

      if (dut.gen_synapse_neuron_signals.spiking_neurons_fifo_input_valid &&
          dut.gen_synapse_neuron_signals.spiking_neurons_fifo_input_ready) begin
        id = int'(dut.gen_synapse_neuron_signals.spiking_neurons_fifo_input_data);
        if (tick != 1 || (id != A && id != C) || spike_seen[id])
          $fatal(1, "Tick %0d: unexpected or duplicate spike from ID %0d", tick, id);
        spike_seen[id] = 1;
      end

      if (dut.gen_full_core_signals.event_internal_valid &&
          dut.gen_full_core_signals.event_internal_ready)
        record_event(queued_event, "feedback FIFO input", feedback_seen);

      if (dut.gen_synapse_neuron_signals.syn_input_fifo_out_valid &&
          dut.gen_synapse_neuron_signals.syn_input_fifo_out_ready)
        record_event(synapse_event, "Synapse input", accepted_seen);
    end
  end

  function automatic logic [ROUTE_W-1:0] route_word(input int weight_id);
    pkt_route_entry_s route;
    route = '0;
    route.payload.neuron_id = ID_W'(DEST[weight_id]);
    route.payload.synapse_id = PKT_EVENT_DATA_SYN_ID_WIDTH_G'(weight_id);
    return ROUTE_W'(route);
  endfunction

  task automatic program_routes(input int source, input int first_weight);
    // Last index 1 means two entries in this line. Lane 0 is in the low bits.
    dut.gen_axon.u_axon.u_memory_mapping_ram.gen_generic_ram.ram[source] =
        {CORE_MAPPING_RAM_LAST_IDX_WIDTH_G'(1),
         ROUTE_ADDR_W'(source), ROUTE_ADDR_W'(source)};
    dut.gen_axon.u_axon.u_routes_uram.gen_generic_uram.ram[source] =
        URAM_WIDTH_G'({route_word(first_weight + 1), route_word(first_weight)});
  endtask

  task automatic run_tick(input int n, input bit stall_feedback);
    logic previous_bank;
    logic [EVENT_W-1:0] held_event;

    if (n > 1 && (core_done !== 1'b1 || scan_busy))
      $fatal(1, "Advanced before Core drained");

    previous_bank = bank;
    enable = 0;
    tick = TIMESTEP_WIDTH_G'(n);
    commits = 0;
    read_seen = '0;
    spike_seen = '0;
    feedback_seen = '0;
    accepted_seen = '0;

    for (int id = 0; id < NEURONS; id++) begin
      tick_input[id] = n == 1 ? ((id == A || id == C) ? 4096 : 0) :
                       n == 2 ? next_sum[id] : 0;
      expected_current[id] = ((expected_current[id] * 768) >>> 10) + tick_input[id];
    end

    if (stall_feedback) begin
      // Block the producer's ready and mask valid at the FIFO input so neither
      // side can transfer. Observe the unmasked branch valid and payload.
      force dut.gen_full_core_signals.event_internal_ready = 1'b0;
      force dut.gen_full_core_signals.event_internal_valid = 1'b0;
    end

    repeat (4) @(negedge clk);
    if (bank !== ~previous_bank)
      $fatal(1, "Tick %0d: missing bank swap", n);

    enable = 1;
    start = 1;
    do @(posedge clk); while (ready !== 1'b1);
    @(negedge clk);
    start = 0;
    while (scan_done !== 1'b1) @(negedge clk);

    if (stall_feedback) begin
      while (!dut.gen_full_core_signals.output_branch_valid[0]) @(negedge clk);
      held_event = queued_event;
      repeat (8) begin
        @(negedge clk);
        if (dut.gen_full_core_signals.output_branch_valid[0] !== 1'b1 ||
            queued_event !== held_event || core_done !== 1'b0 ||
            feedback_seen != '0 || accepted_seen != '0 || bank !== ~previous_bank)
          $fatal(1, "Feedback changed or Core completed during backpressure");
        stalled_cycles++;
      end
      release dut.gen_full_core_signals.event_internal_valid;
      release dut.gen_full_core_signals.event_internal_ready;
    end

    while (core_done !== 1'b1) @(negedge clk);

    if (scan_busy || commits != NEURONS || read_seen !== '1 || bank !== ~previous_bank)
      $fatal(1, "Tick %0d: scan or bank did not complete as expected", n);
    if (n == 1) begin
      if (spike_seen !== 3'b101 || feedback_seen !== '1 || accepted_seen !== '1)
        $fatal(1, "Tick 1: spikes=%b feedback=%b Synapse accepted=%b",
               spike_seen, feedback_seen, accepted_seen);
    end else if (spike_seen != '0 || feedback_seen != '0 || accepted_seen != '0)
      $fatal(1, "Tick %0d: unexpected additional activity", n);

    $display("PASS tick %0d B input=%0d C input=%0d", n, tick_input[B], tick_input[C]);
  endtask

  task automatic run_case(input bit stall_feedback);
    logic [URAM_WIDTH_G-1:0] weight_word;
    rst = 1;
    enable = 0;
    tick = '0;
    stalled_cycles = 0;
    repeat (4) @(negedge clk);

    for (int id = 0; id < NEURONS; id++) begin
      expected_current[id] = 0;
      next_sum[id] = 0;
      dut.gen_weight_sum_ram.u_weight_sum_ram.ram_0.gen_generic_ram.ram[id] = '0;
      dut.gen_weight_sum_ram.u_weight_sum_ram.ram_1.gen_generic_ram.ram[id] =
          (id == A || id == C) ? pack_sum(4096) : '0;
      dut.gen_neuron.u_neuron_wrapper.u_state_ram.gen_generic_ram.ram[id] = '0;
      dut.gen_neuron.u_neuron_wrapper.u_timestep_ram.gen_generic_ram.ram[id] = '0;
      dut.gen_neuron.u_neuron_wrapper.gen_reservoir_neuron
          .u_reservoir_state_ram.gen_generic_ram.ram[id] = '0;
    end

    weight_word = '0;
    for (int i = 0; i < EVENTS; i++) begin
      weight_word[i*WEIGHT_WIDTH_G +: WEIGHT_WIDTH_G] = WEIGHT_WIDTH_G'(WEIGHT[i]);
      next_sum[DEST[i]] += WEIGHT[i];
    end
    program_routes(A, 0);
    program_routes(C, 2);
    dut.gen_synapse.u_synapse.u_weight_ram.gen_generic_uram.ram[0] = weight_word;

    rst = 0;
    run_tick(1, stall_feedback);
    run_tick(2, 0);
    run_tick(3, 0);
    run_tick(4, 0); // Revisit the bank that contained the fan-in sums.
    $display("PASS four events accepted exactly once, stalls=%0d", stalled_cycles);
  endtask

  initial begin
    $dumpfile("reservoir_checkpoint7.vcd");
    $dumpvars(0, tb_reservoir_checkpoint7);
    run_case(0);
    run_case(1);
    $display("PASS checkpoint 7: fan-out, repeated destinations, and backpressure");
    $finish;
  end

  initial begin
    #50000;
    $fatal(1, "Checkpoint 7 timeout at tick %0d", tick);
  end
endmodule
