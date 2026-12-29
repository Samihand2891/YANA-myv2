`timescale 1ns/1ps
`include "global_params.vh"

module tb_reservoir_checkpoint6;
  localparam int ID_W = CORE_NEURON_ID_WIDTH_G;
  localparam int SUM_W = WEIGHT_SUM_WIDTH_G;
  localparam int ENTRY_W = CORE_WEIGHT_SUM_RAM_DATA_WIDTH_G;
  localparam int ROUTE_ADDR_W = CORE_ROUTES_RAM_ADDR_WIDTH_G;

  localparam logic [ENTRY_W-1:0] PACKED_INPUT = {SUM_W'(4096), 1'b1};

  logic clk = 0;
  always #5 clk = ~clk;

  logic rst = 1, enable = 0, start = 0;
  logic ready, scan_busy, scan_done, core_done, packet_valid;
  logic [TIMESTEP_WIDTH_G-1:0] tick = '0;

  int a_id, b_id;
  int commits, spikes, feedback_events, writes;
  int expected_spike, expected_dest;
  int reference_current [2];
  logic [ENTRY_W-1:0] expected_input [2];
  logic [1:0] reads_seen;

  wire bank = dut.gen_ts_det_toggle.ts_det_toggle_d;

  Core #(
    .CORE_TYPE("FULL"),
    .VENDOR("GENERIC"),
    .RESERVOIR_MODE(1'b1),
    .RESERVOIR_NEURON_COUNT(2)
  ) dut (
    .clk_i(clk), .rst_i(rst), .enable_i(enable), .timestep_i(tick),
    .init_i(1'b0), .core_done_o(core_done), .core_idle_o(),
    .packet_in_ready_o(), .packet_in_valid_i(1'b0), .packet_in_data_i('0),
    .packet_out_ready_i(1'b1), .packet_out_valid_o(packet_valid),
    .packet_out_data_o(),
    .scan_start_valid_i(start), .scan_start_ready_o(ready),
    .scan_busy_o(scan_busy), .scan_done_o(scan_done)
  );

  // Capture the address at the read edge and sample the RAM after it updates.
  always @(posedge clk) begin : check_reads
    int id;
    if (!rst && enable && dut.gen_synapse_neuron_signals.weight_sum_port_b_re) begin
      id = int'(dut.gen_synapse_neuron_signals.weight_sum_port_b_raddr);
      if (id < 0 || id > 1)
        $fatal(1, "Unexpected RAM read ID %0d", id);
      if (reads_seen[id])
        $fatal(1, "Tick %0d: duplicate RAM read for ID %0d", tick, id);

      #1;
      if (dut.gen_synapse_neuron_signals.weight_sum_port_b_data_out !==
          expected_input[id])
        $fatal(1, "Tick %0d ID %0d: RAM expected %h, got %h",
               tick, id, expected_input[id],
               dut.gen_synapse_neuron_signals.weight_sum_port_b_data_out);
      reads_seen[id] = 1'b1;
    end
  end

  always @(posedge clk) begin
    if (!rst && enable) begin
      if (packet_valid)
        $fatal(1, "Tick %0d: emitted an off-core packet", tick);

      if (dut.gen_neuron.wrapper_commit) begin
        if (commits >= 2 || dut.gen_neuron.wrapper_commit_id !== ID_W'(commits))
          $fatal(1, "Tick %0d: unexpected commit ID %0d",
                 tick, dut.gen_neuron.wrapper_commit_id);

        if ($signed(dut.gen_neuron.u_neuron_wrapper.reservoir_current_out)
            !== NEURON_STATE_WIDTH_G'(reference_current[commits]))
          $fatal(1, "Tick %0d ID %0d: current expected %0d, got %0d",
                 tick, commits, reference_current[commits],
                 $signed(dut.gen_neuron.u_neuron_wrapper.reservoir_current_out));

        commits = commits + 1;
      end

      if (dut.gen_synapse_neuron_signals.spiking_neurons_fifo_input_valid &&
          dut.gen_synapse_neuron_signals.spiking_neurons_fifo_input_ready) begin
        if (expected_spike < 0 ||
            dut.gen_synapse_neuron_signals.spiking_neurons_fifo_input_data
              !== ID_W'(expected_spike))
          $fatal(1, "Tick %0d: unexpected spike ID %0d",
                 tick, dut.gen_synapse_neuron_signals.spiking_neurons_fifo_input_data);
        spikes = spikes + 1;
      end

      if (dut.gen_full_core_signals.event_internal_valid &&
          dut.gen_full_core_signals.event_internal_ready) begin
        if (expected_dest < 0 ||
            dut.gen_full_core_signals.event_internal_data !==
              {CORE_WEIGHT_ID_WIDTH_G'(0), ID_W'(expected_dest)})
          $fatal(1, "Tick %0d: unexpected feedback payload", tick);
        feedback_events = feedback_events + 1;
      end

      if (dut.gen_synapse_neuron_signals.weight_sum_port_a_we) begin
        if (expected_dest < 0 ||
            dut.gen_synapse_neuron_signals.weight_sum_port_a_waddr !== ID_W'(expected_dest) ||
            dut.gen_synapse_neuron_signals.weight_sum_port_a_data_in !== PACKED_INPUT)
          $fatal(1, "Tick %0d: unexpected Synapse write", tick);
        writes = writes + 1;
      end
    end
  end

  // Each source maps to one route at lane 0 of its own route RAM line.
  task automatic program_route(input int source, input int destination);
    pkt_route_entry_s route;
    route = '0;
    route.payload.neuron_id = ID_W'(destination);
    dut.gen_axon.u_axon.u_memory_mapping_ram.gen_generic_ram.ram[source] =
        {CORE_MAPPING_RAM_LAST_IDX_WIDTH_G'(0),
         ROUTE_ADDR_W'(source), ROUTE_ADDR_W'(source)};
    dut.gen_axon.u_axon.u_routes_uram.gen_generic_uram.ram[source] =
        URAM_WIDTH_G'(route);
  endtask

  task automatic run_tick(input int n, input int input_id,
                          input int spike_id, input int destination);
    logic previous_bank;
    int expected_events;

    if (n > 1 && (core_done !== 1'b1 || scan_busy !== 1'b0))
      $fatal(1, "Cannot advance before the previous tick drains");

    previous_bank = bank;
    enable = 0;
    tick = TIMESTEP_WIDTH_G'(n);
    commits = 0;
    spikes = 0;
    feedback_events = 0;
    writes = 0;
    reads_seen = '0;
    expected_spike = spike_id;
    expected_dest = destination;

    for (int id = 0; id < 2; id++) begin
      expected_input[id] = id == input_id ? PACKED_INPUT : '0;
      // Q10 synaptic decay is 768/1024. This fixture never saturates.
      reference_current[id] =
          ((reference_current[id] * 768) >>> 10) +
          (id == input_id ? 4096 : 0);
    end

    repeat (4) @(negedge clk);
    if (bank !== ~previous_bank)
      $fatal(1, "Tick %0d: bank did not swap", n);

    enable = 1;
    start = 1;
    do @(posedge clk); while (ready !== 1'b1);
    @(negedge clk);
    start = 0;

    while (scan_done !== 1'b1) @(negedge clk);
    while (core_done !== 1'b1) @(negedge clk);

    expected_events = destination >= 0 ? 1 : 0;
    if (commits != 2 || reads_seen !== 2'b11 ||
        spikes != (spike_id >= 0 ? 1 : 0) ||
        feedback_events != expected_events || writes != expected_events ||
        bank !== ~previous_bank)
      $fatal(1, "Tick %0d: commits=%0d reads=%b spikes=%0d feedback=%0d writes=%0d",
             n, commits, reads_seen, spikes, feedback_events, writes);

    $display("PASS tick %0d: spike ID=%0d, A current=%0d, B current=%0d",
             n, spike_id, reference_current[a_id], reference_current[b_id]);
  endtask

  task automatic run_order(input int source, input int other);
    rst = 1;
    enable = 0;
    tick = '0;
    a_id = source;
    b_id = other;
    repeat (4) @(negedge clk);

    for (int id = 0; id < 2; id++) begin
      reference_current[id] = 0;
      dut.gen_weight_sum_ram.u_weight_sum_ram.ram_0.gen_generic_ram.ram[id] = '0;
      dut.gen_weight_sum_ram.u_weight_sum_ram.ram_1.gen_generic_ram.ram[id] =
          id == a_id ? PACKED_INPUT : '0;
      dut.gen_neuron.u_neuron_wrapper.u_state_ram.gen_generic_ram.ram[id] = '0;
      dut.gen_neuron.u_neuron_wrapper.u_timestep_ram.gen_generic_ram.ram[id] = '0;
      dut.gen_neuron.u_neuron_wrapper.gen_reservoir_neuron
          .u_reservoir_state_ram.gen_generic_ram.ram[id] = '0;
    end

    program_route(a_id, b_id);
    program_route(b_id, a_id);
    // Both routes reference weight ID 0, lane 0, of this word.
    dut.gen_synapse.u_synapse.u_weight_ram.gen_generic_uram.ram[0] =
        URAM_WIDTH_G'(4096);

    rst = 0;
    run_tick(1, a_id, a_id, b_id);
    run_tick(2, b_id, b_id, a_id);
    run_tick(3, a_id,   -1,   -1);
    $display("PASS closed loop: A=%0d B=%0d", a_id, b_id);
  endtask

  initial begin
    $dumpfile("reservoir_checkpoint6.vcd");
    $dumpvars(0, tb_reservoir_checkpoint6);
    run_order(0, 1);
    run_order(1, 0);
    $display("PASS checkpoint 6 in both scan orders");
    $finish;
  end

  initial begin
    #50000;
    $fatal(1, "Checkpoint 6 timeout at tick %0d", tick);
  end
endmodule