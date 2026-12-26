`timescale 1ns/1ps
`include "global_params.vh"

module tb_reservoir_wrapper;
  localparam int ID_WIDTH  = CORE_NEURON_ID_WIDTH_G;
  localparam int SUM_WIDTH = CORE_WEIGHT_SUM_RAM_DATA_WIDTH_G - 1;
  localparam int ADDR_WIDTH = CORE_WEIGHT_SUM_RAM_ADDR_WIDTH_G;
  typedef logic [ID_WIDTH-1:0] neuron_id_t;
  typedef logic [TIMESTEP_WIDTH_G-1:0] tick_t;
  typedef logic signed [SUM_WIDTH-1:0] weight_sum_t;
  typedef logic signed [NEURON_STATE_WIDTH_G-1:0] neuron_state_t;

  logic clk = 1'b0;
  logic rst = 1'b1;
  always #5 clk = ~clk;

  tick_t timestep = '0;
  logic done;
  logic id_valid = 1'b0, id_ready;
  neuron_id_t neuron_id = '0;
  logic spike_valid;
  neuron_id_t spike_id;
  logic reset_valid = 1'b0, reset_ready;
  logic [PKT_CMD_RQ_WORD_WIDTHS_SUM_G-1:0] reset_data = '0;

  logic sum_re, sum_we;
  logic [ADDR_WIDTH-1:0] sum_raddr, sum_waddr;
  weight_sum_t sum_rdata, sum_wdata;
  weight_sum_t sums [0:(1 << ADDR_WIDTH)-1];

  int spike_count = 0;
  neuron_id_t last_spike_id = '0;

  always @(posedge clk) begin
    if (sum_re)
      sum_rdata <= sums[sum_raddr];
    if (sum_we)
      sums[sum_waddr] <= sum_wdata;

    // The spike sink is always ready, so each valid cycle transfers one spike.
    if (!rst && spike_valid) begin
      spike_count <= spike_count + 1;
      last_spike_id <= spike_id;
    end
  end

  NeuronWrapper #(
    .VENDOR("GENERIC"),
    .RESERVOIR_MODE(1'b1)
  ) dut (
    .clk_i(clk),
    .rst_i(rst),
    .enable_i(1'b1),
    .init_i(1'b0),
    .timestep_i(timestep),
    .core_came_out_of_reset_i(1'b0),
    .done_o(done),
    .hot_neuron_in_ready_o(id_ready),
    .hot_neuron_in_valid_i(id_valid),
    .hot_neuron_in_data_i(neuron_id),
    .spiking_neuron_out_ready_i(1'b1),
    .spiking_neuron_out_valid_o(spike_valid),
    .spiking_neuron_out_data_o(spike_id),
    .weight_sum_ram_re_o(sum_re),
    .weight_sum_ram_raddr_o(sum_raddr),
    .weight_sum_ram_data_i(sum_rdata),
    .weight_sum_ram_we_o(sum_we),
    .weight_sum_ram_waddr_o(sum_waddr),
    .weight_sum_ram_data_o(sum_wdata),
    .spike_threshold_reg_ce_i(1'b0),
    .spike_threshold_reg_data_i('0),
    .tau_mem_inv_reg_ce_i(1'b0),
    .tau_mem_inv_reg_data_i('0),
    .leak_lut_we_i(1'b0),
    .leak_lut_addr_i('0),
    .leak_lut_data_i('0),
    .forced_update_in_ready_o(),
    .forced_update_in_valid_i(1'b0),
    .forced_update_in_data_i('0),
    .state_readout_in_ready_o(),
    .state_readout_in_valid_i(1'b0),
    .state_readout_in_data_i('0),
    .state_reset_in_ready_o(reset_ready),
    .state_reset_in_valid_i(reset_valid),
    .state_reset_in_data_i(reset_data),
    .state_readout_out_ready_i(1'b1),
    .state_readout_out_valid_o(),
    .state_readout_out_data_o()
  );

  task automatic reset_neurons;
    @(negedge clk);
    // The wrapper packs reset commands as {end ID, start ID, timestep}.
    reset_data = {neuron_id_t'(4), neuron_id_t'(3), tick_t'(0)};
    reset_valid = 1'b1;
    do @(posedge clk); while (reset_ready !== 1'b1);

    @(negedge clk);
    reset_valid = 1'b0;
    do @(negedge clk); while (done !== 1'b1);
  endtask

  task automatic check_update(
    input neuron_id_t id,
    input tick_t tick,
    input weight_sum_t incoming_sum,
    input neuron_state_t expected_current,
    input tick_t expected_expiry,
    input bit expected_spike
  );
    int spikes_before;

    @(negedge clk);
    spikes_before = spike_count;
    timestep = tick;
    sums[id] = incoming_sum;
    neuron_id = id;
    id_valid = 1'b1;
    do @(posedge clk); while (id_ready !== 1'b1);

    @(negedge clk);
    id_valid = 1'b0;

    // Sample the result on the same edge that commits it to RAM.
    do @(posedge clk); while (dut.neuron_commit !== 1'b1);
    if (dut.inst_neuron_out_id_d !== id
        || dut.inst_neuron_out_state_d !== '0
        || dut.reservoir_current_out !== expected_current
        || dut.reservoir_expiry_out !== expected_expiry
        || dut.inst_neuron_out_spike_d !== expected_spike)
      $fatal(1, "tick %0d ID %0d: got ID=%0d V=%0d I=%0d expiry=%0d spike=%b, expected V=0 I=%0d expiry=%0d spike=%b",
             tick, id, dut.inst_neuron_out_id_d,
             $signed(dut.inst_neuron_out_state_d), dut.reservoir_current_out,
             dut.reservoir_expiry_out, dut.inst_neuron_out_spike_d,
             expected_current, expected_expiry, expected_spike);

    // Wait for the wrapper, including its spike output buffer, to drain.
    do @(negedge clk); while (done !== 1'b1);
    if (spike_count - spikes_before != int'(expected_spike)
        || (expected_spike && last_spike_id !== id))
      $fatal(1, "tick %0d ID %0d: wrong number of spike transfers or wrong spike ID",
             tick, id);
    if (sums[id] !== '0)
      $fatal(1, "tick %0d ID %0d: input sum was not cleared", tick, id);

    $display("PASS ID=%0d tick=%0d V=0 I=%0d expiry=%0d spike=%b",
             id, tick, expected_current, expected_expiry, expected_spike);
  endtask

  initial begin
    $dumpfile("reservoir_wrapper.vcd");
    $dumpvars(0, tb_reservoir_wrapper);
    repeat (3) @(negedge clk);
    rst = 1'b0;
    reset_neurons();

    check_update(3, 10, 3072, 3072, 14, 1'b1);
    check_update(3, 11,    0, 2304, 14, 1'b0);
    check_update(4, 11,    0,    0,  0, 1'b0);

    $display("PASS: reservoir wrapper state readback and ID isolation");
    $finish;
  end

  initial begin
    #10000;
    $fatal(1, "Wrapper timeout at tick %0d, ID %0d", timestep, neuron_id);
  end
endmodule


