`timescale 1ns/1ps
`include "global_params.vh"

module tb_reservoir_checkpoints_3_to_5;
  localparam int ID_W = CORE_NEURON_ID_WIDTH_G;
  localparam int SUM_W = WEIGHT_SUM_WIDTH_G;
  localparam int ENTRY_W = CORE_WEIGHT_SUM_RAM_DATA_WIDTH_G;

  logic clk = 0;
  always #5 clk = ~clk;
  logic rst = 1, enable = 0, start = 0;
  logic ready, scan_busy, scan_done, core_done, packet_valid;
  pkt_noc_event_data_s packet_data;
  logic [TIMESTEP_WIDTH_G-1:0] tick = 0;
  int source_id, dest_id;
  int commits, spikes, feedback_events, sum_writes;
  int expected_current;
  logic [ENTRY_W-1:0] expected_input;
  wire bank = dut.gen_ts_det_toggle.ts_det_toggle_d;
  wire [ENTRY_W-1:0] dest_bank0 =
      dut.gen_weight_sum_ram.u_weight_sum_ram.ram_0.gen_generic_ram.ram[dest_id];
  wire [ENTRY_W-1:0] dest_bank1 =
      dut.gen_weight_sum_ram.u_weight_sum_ram.ram_1.gen_generic_ram.ram[dest_id];

  Core #(
    .CORE_TYPE("FULL"), .VENDOR("GENERIC"),
    .RESERVOIR_MODE(1'b1), .RESERVOIR_NEURON_COUNT(2)
  ) dut (
    .clk_i(clk), .rst_i(rst), .enable_i(enable), .timestep_i(tick),
    .init_i(1'b0), .core_done_o(core_done), .core_idle_o(),
    .packet_in_ready_o(), .packet_in_valid_i(1'b0), .packet_in_data_i('0),
    .packet_out_ready_i(1'b1), .packet_out_valid_o(packet_valid), .packet_out_data_o(packet_data),
    .scan_start_valid_i(start), .scan_start_ready_o(ready),
    .scan_busy_o(scan_busy), .scan_done_o(scan_done)
  );

  always @(posedge clk) begin
    if (!rst && enable) begin
      if (packet_valid)
        $fatal(1, "Unexpected packet %h, branch=%b route=%h state_readout=%b", packet_data, dut.gen_full_core_signals.output_branch_valid, dut.gen_axon_signals.spike_output_fifo_output_data, dut.gen_synapse_neuron_signals.state_readout_out_valid);
      if (dut.gen_neuron.wrapper_commit) begin
        if (commits >= 2 || dut.gen_neuron.wrapper_commit_id !== ID_W'(commits))
          $fatal(1, "Tick %0d: expected commit ID %0d", tick, commits);
        if (commits == dest_id &&
            dut.gen_neuron.u_neuron_wrapper.reservoir_current_out !==
              NEURON_STATE_WIDTH_G'(expected_current))
          $fatal(1, "Tick %0d: B current expected %0d, got %0d", tick,
                 expected_current, $signed(dut.gen_neuron.u_neuron_wrapper.reservoir_current_out));
        commits <= commits + 1;
      end
      if (dut.gen_synapse_neuron_signals.weight_sum_port_b_re &&
          dut.gen_synapse_neuron_signals.weight_sum_port_b_raddr == ID_W'(dest_id)) begin
        #1;
        if (dut.gen_synapse_neuron_signals.weight_sum_port_b_data_out !== expected_input)
          $fatal(1, "Tick %0d: unexpected packed input for B", tick);
      end
    end
  end

  always @(posedge clk) begin
    if (!rst && enable) begin
      if (dut.gen_synapse_neuron_signals.spiking_neurons_fifo_input_ready &&
          dut.gen_synapse_neuron_signals.spiking_neurons_fifo_input_valid) begin
        if (tick != 1 || dut.gen_synapse_neuron_signals.spiking_neurons_fifo_input_data !== ID_W'(source_id))
          $fatal(1, "Unexpected spike at tick %0d", tick);
        spikes <= spikes + 1;
      end
      if (dut.gen_full_core_signals.event_internal_ready &&
          dut.gen_full_core_signals.event_internal_valid) begin
        if (tick != 1 || dut.gen_full_core_signals.event_internal_data !==
            {CORE_WEIGHT_ID_WIDTH_G'(0), ID_W'(dest_id)})
          $fatal(1, "Wrong local feedback payload at tick %0d", tick);
        feedback_events <= feedback_events + 1;
      end
      if (dut.gen_synapse_neuron_signals.weight_sum_port_a_we) begin
        if (tick != 1 || dut.gen_synapse_neuron_signals.weight_sum_port_a_waddr !== ID_W'(dest_id) ||
            dut.gen_synapse_neuron_signals.weight_sum_port_a_data_in !== {SUM_W'(512), 1'b1})
          $fatal(1, "Unexpected Synapse write at tick %0d", tick);
        sum_writes <= sum_writes + 1;
      end
    end
  end

  task automatic begin_tick(input int new_tick, input int current_value,
                            input logic [ENTRY_W-1:0] input_entry);
    logic previous_bank;
    if (new_tick > 1 && (core_done !== 1'b1 || scan_busy !== 1'b0))
      $fatal(1, "Caller advanced before Core drained");
    previous_bank = bank;
    enable = 0;
    tick = TIMESTEP_WIDTH_G'(new_tick);
    commits = 0;
    expected_current = current_value;
    expected_input = input_entry;
    @(negedge clk);
    if (bank !== ~previous_bank)
      $fatal(1, "Tick %0d: missing bank swap", tick);
    repeat (3) begin
      @(negedge clk);
      if (bank !== ~previous_bank)
        $fatal(1, "Tick %0d: repeated bank swap", tick);
    end
    enable = 1;
    start = 1;
    do @(posedge clk); while (ready !== 1'b1);
    @(negedge clk);
    start = 0;
    while (scan_done !== 1'b1) @(negedge clk);
    if (commits != 2 || scan_busy || bank !== ~previous_bank)
      $fatal(1, "Tick %0d: wrong scan completion or bank", tick);
  endtask

  task automatic run_order(input int a, input int b);
    pkt_route_entry_s route;
    rst = 1;
    enable = 0;
    tick = 0;
    source_id = a;
    dest_id = b;
    spikes = 0;
    feedback_events = 0;
    sum_writes = 0;
    repeat (4) @(negedge clk);

    // Tick 1 selects bank 1 for wrapper reads and bank 0 for Synapse writes.
    for (int id = 0; id < 2; id++) begin
      dut.gen_weight_sum_ram.u_weight_sum_ram.ram_0.gen_generic_ram.ram[id] = '0;
      dut.gen_weight_sum_ram.u_weight_sum_ram.ram_1.gen_generic_ram.ram[id] =
          id == a ? {SUM_W'(4096), 1'b1} : '0;
      dut.gen_neuron.u_neuron_wrapper.u_state_ram.gen_generic_ram.ram[id] = '0;
      dut.gen_neuron.u_neuron_wrapper.u_timestep_ram.gen_generic_ram.ram[id] = '0;
      dut.gen_neuron.u_neuron_wrapper.gen_reservoir_neuron
          .u_reservoir_state_ram.gen_generic_ram.ram[id] = '0;
    end

    // One local route at line 0, lane 0. A maps to start=end=0, last_idx=0.
    dut.gen_axon.u_axon.u_memory_mapping_ram.gen_generic_ram.ram[a] = '0;
    route = '0;
    route.payload.neuron_id = ID_W'(b);
    dut.gen_axon.u_axon.u_routes_uram.gen_generic_uram.ram[0] =
        URAM_WIDTH_G'(route);
    dut.gen_synapse.u_synapse.u_weight_ram.gen_generic_uram.ram[0] = URAM_WIDTH_G'(512);
    rst = 0;

    // Stall both sides of the feedback FIFO's output handshake.
    force dut.gen_full_core_signals.feedback_fifo_output_valid = 1'b0;
    force dut.gen_full_core_signals.feedback_fifo_output_ready = 1'b0;
    begin_tick(1, 0, '0);
    while (feedback_events == 0) @(negedge clk);
    repeat (4) begin
      @(negedge clk);
      if (core_done !== 1'b0 || bank !== 1'b1 ||
          dut.gen_full_core_signals.feedback_fifo_empty || sum_writes != 0 || dest_bank0 !== '0)
        $fatal(1, "Core appeared drained or changed banks with feedback pending");
    end
    release dut.gen_full_core_signals.feedback_fifo_output_valid;
    release dut.gen_full_core_signals.feedback_fifo_output_ready;

    while (core_done !== 1'b1) @(negedge clk);
    if (spikes != 1 || feedback_events != 1 || sum_writes != 1 ||
        dest_bank0 !== {SUM_W'(512), 1'b1} || dest_bank1 !== '0)
      $fatal(1, "After drain: spikes=%0d events=%0d writes=%0d bank0=%h bank1=%h", spikes, feedback_events, sum_writes, dest_bank0, dest_bank1);
    $display("PASS checkpoint 4 and drain: A=%0d B=%0d", a, b);

    begin_tick(2, 512, {SUM_W'(512), 1'b1});
    while (core_done !== 1'b1) @(negedge clk);
    if (dest_bank0 !== '0)
      $fatal(1, "B's consumed entry was not cleared");

    begin_tick(3, 384, '0);
    while (core_done !== 1'b1) @(negedge clk);
    begin_tick(4, 288, '0);
    while (core_done !== 1'b1) @(negedge clk);
    $display("PASS checkpoints 3 and 5: A=%0d B=%0d", a, b);
  endtask

  initial begin
    $dumpfile("reservoir_checkpoints_3_to_5.vcd");
    $dumpvars(0, tb_reservoir_checkpoints_3_to_5);
    run_order(0, 1);
    run_order(1, 0);
    $display("PASS checkpoints 3 to 5 in both scan orders");
    $finish;
  end

  initial begin
    #50000;
    $fatal(1, "Timeout: tick=%0d scan_busy=%b core_done=%b feedback=%0d",
           tick, scan_busy, core_done, feedback_events);
  end
endmodule
