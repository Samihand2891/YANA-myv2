`timescale 1ns/1ps
`include "global_params.vh"

module tb_reservoir_core_scan;
  localparam int NEURON_COUNT = 4;
  localparam int TEST_NEURON = 2;

  logic clk = 1'b0;
  logic rst = 1'b1;
  logic enable = 1'b0;
  logic [TIMESTEP_WIDTH_G-1:0] timestep = '0;
  logic scan_start_valid = 1'b0;
  logic scan_start_ready, scan_busy, scan_done, core_done;
  int committed = 0;
  int expected_current = 0;

  always #5 clk = ~clk;

  Core #(
    .CORE_TYPE("FULL"),
    .VENDOR("GENERIC"),
    .RESERVOIR_MODE(1'b1),
    .RESERVOIR_NEURON_COUNT(NEURON_COUNT)
  ) dut (
    .clk_i(clk),
    .rst_i(rst),
    .enable_i(enable),
    .timestep_i(timestep),
    .init_i(1'b0),
    .core_done_o(core_done),
    .core_idle_o(),
    .packet_in_ready_o(),
    .packet_in_valid_i(1'b0),
    .packet_in_data_i('0),
    .packet_out_ready_i(1'b1),
    .packet_out_valid_o(),
    .packet_out_data_o(),
    .scan_start_valid_i(scan_start_valid),
    .scan_start_ready_o(scan_start_ready),
    .scan_busy_o(scan_busy),
    .scan_done_o(scan_done)
  );

  always @(posedge clk) begin
    if (!rst && scan_busy && core_done)
      $fatal(1, "Core reported done while scan was busy");

    if (!rst && dut.gen_neuron.wrapper_commit) begin
      if (!scan_busy || committed >= NEURON_COUNT
          || dut.gen_neuron.wrapper_commit_id !== CORE_NEURON_ID_WIDTH_G'(committed))
        $fatal(1, "Tick %0d: unexpected commit ID %0d, expected %0d",
               timestep, dut.gen_neuron.wrapper_commit_id, committed);
      if ($signed(dut.gen_neuron.u_neuron_wrapper.reservoir_current_out)
          !== NEURON_STATE_WIDTH_G'(committed == TEST_NEURON ? expected_current : 0))
        $fatal(1, "Tick %0d: unexpected current on ID %0d", timestep, committed);
      committed <= committed + 1;
    end
  end

  task automatic run_scan(input int tick, input int current_after);
    @(negedge clk);
    enable = 1'b0;
    timestep = TIMESTEP_WIDTH_G'(tick);
    committed = 0;
    expected_current = current_after;
    repeat (4) @(negedge clk);
    enable = 1'b1;
    scan_start_valid = 1'b1;
    do @(posedge clk); while (scan_start_ready !== 1'b1);
    @(negedge clk);
    scan_start_valid = 1'b0;

    while (scan_done !== 1'b1) @(negedge clk);
    if (scan_busy || committed != NEURON_COUNT)
      $fatal(1, "Tick %0d: scan completed with %0d commits", tick, committed);
    $display("PASS tick=%0d commits=%0d residual current(ID %0d)=%0d",
             tick, committed, TEST_NEURON, current_after);
    @(negedge clk);
    if (scan_done !== 1'b0)
      $fatal(1, "scan_done must be a one-cycle pulse");
    while (core_done !== 1'b1) @(negedge clk);
  endtask

  initial begin
    repeat (3) @(negedge clk);

    // Seed the generic memories directly to isolate the Core scan interface.
    for (int id = 0; id < NEURON_COUNT; id++) begin
      dut.gen_weight_sum_ram.u_weight_sum_ram.ram_0.gen_generic_ram.ram[id] = '0;
      dut.gen_weight_sum_ram.u_weight_sum_ram.ram_1.gen_generic_ram.ram[id] = '0;
      dut.gen_neuron.u_neuron_wrapper.u_state_ram.gen_generic_ram.ram[id] = '0;
      dut.gen_neuron.u_neuron_wrapper.u_timestep_ram.gen_generic_ram.ram[id] = '0;
      dut.gen_neuron.u_neuron_wrapper.gen_reservoir_neuron
          .u_reservoir_state_ram.gen_generic_ram.ram[id] =
          {NEURON_STATE_WIDTH_G'(id == TEST_NEURON ? 1024 : 0), TIMESTEP_WIDTH_G'(0)};
    end

    rst = 1'b0;
    run_scan(1, 768);
    run_scan(2, 576);

    $display("PASS: reservoir Core scanned IDs 0 through 3 on both silent ticks");
    $finish;
  end

  initial begin
    #10000;
    $fatal(1, "Core scan timeout at tick %0d after %0d commits", timestep, committed);
  end
endmodule
