// Code to update membrane 

module reservoir_lif_neuron #(
    parameter int ID_WIDTH = 10,
    parameter int STATE_WIDTH = 20,
    parameter int WEIGHT_SUM_WIDTH = STATE_WIDTH,
    parameter int TICK_WIDTH = 16,
    parameter int FRAC_BITS = 10
) (
    input logic clk_i, rst_i,
    input logic in_valid_i,
    output logic in_ready_o,
    input logic [ID_WIDTH-1:0] in_id_i,
    input logic signed [STATE_WIDTH-1:0] in_membrane_i, in_current_i,
    input logic signed [WEIGHT_SUM_WIDTH-1:0] in_weight_sum_i,
    input logic [TICK_WIDTH-1:0] in_tick_i, in_refractory_until_i,
    input logic [FRAC_BITS:0] syn_decay_i,

    output logic out_valid_o,
    input logic out_ready_i,
    output logic [ID_WIDTH-1:0] out_id_o,
    output logic signed [STATE_WIDTH-1:0] out_membrane_o, out_current_o,
    output logic [TICK_WIDTH-1:0] out_refractory_until_o,
    output logic out_spike_o
);

// Constants and signals live at module scope so the whole module can see them.
localparam int PRODUCT_CALC_WIDTH = STATE_WIDTH + FRAC_BITS + 3;
localparam int CALC_WIDTH = (PRODUCT_CALC_WIDTH > WEIGHT_SUM_WIDTH + 1)
                         ? PRODUCT_CALC_WIDTH : WEIGHT_SUM_WIDTH + 1;
localparam logic signed [CALC_WIDTH-1:0] STATE_MAX =
    ({{(CALC_WIDTH-1){1'b0}}, 1'b1} << (STATE_WIDTH-1)) - 1;
localparam logic signed [CALC_WIDTH-1:0] STATE_MIN = -STATE_MAX - 1;
localparam logic signed [STATE_WIDTH-1:0] SPIKE_THRESHOLD = STATE_WIDTH'(1) <<< FRAC_BITS;
localparam logic signed [STATE_WIDTH-1:0] MEMBRANE_RESET = '0;
// A spike at tick k blocks k+1 through k+3.
localparam logic [TICK_WIDTH-1:0] REFRACTORY_INTERVAL = TICK_WIDTH'(4);

// Test coefficients with FRAC_BITS = 10.
localparam logic [FRAC_BITS:0] MEMBRANE_DECAY = 896; // 0.875
localparam logic [FRAC_BITS:0] CURRENT_GAIN   = 384; // 0.375

// Current decay
logic signed [CALC_WIDTH-1:0] product, current_sum;
logic signed [STATE_WIDTH-1:0] next_current;
assign product     = in_current_i * $signed({1'b0, syn_decay_i});
assign current_sum = (product >>> FRAC_BITS) + CALC_WIDTH'(in_weight_sum_i);

always @* begin
    if (current_sum > STATE_MAX)      next_current = STATE_MAX[STATE_WIDTH-1:0];
    else if (current_sum < STATE_MIN) next_current = STATE_MIN[STATE_WIDTH-1:0];
    else                              next_current = current_sum[STATE_WIDTH-1:0];
end

// Membrane update
logic signed [CALC_WIDTH-1:0] membrane_product, current_drive, membrane_sum, membrane_scaled;
logic signed [STATE_WIDTH-1:0] next_membrane;

assign membrane_product = in_membrane_i * $signed({1'b0, MEMBRANE_DECAY});
assign current_drive    = next_current  * $signed({1'b0, CURRENT_GAIN});
assign membrane_sum     = membrane_product + current_drive;
assign membrane_scaled  = membrane_sum >>> FRAC_BITS;

always @* begin
    if (membrane_scaled > STATE_MAX)      next_membrane = STATE_MAX[STATE_WIDTH-1:0];
    else if (membrane_scaled < STATE_MIN) next_membrane = STATE_MIN[STATE_WIDTH-1:0];
    else                                  next_membrane = membrane_scaled[STATE_WIDTH-1:0];
end

logic refractory_active, spike_next;
// The logical tick counter must not wrap within a trial.
assign refractory_active = (in_tick_i < in_refractory_until_i);
assign spike_next = !refractory_active && (next_membrane >= SPIKE_THRESHOLD);

// Ready/valid output register
assign in_ready_o = !rst_i && !out_valid_o;

always_ff @(posedge clk_i) begin
    if (rst_i) begin
        out_valid_o            <= 1'b0;
        out_id_o               <= '0;
        out_membrane_o         <= '0;
        out_current_o          <= '0;
        out_refractory_until_o <= '0;
        out_spike_o            <= 1'b0;
    end else if (in_valid_i && in_ready_o) begin
        out_valid_o            <= 1'b1;
        out_id_o               <= in_id_i;
        out_membrane_o         <= (refractory_active || spike_next) ? MEMBRANE_RESET : next_membrane;
        out_current_o          <= next_current;
        out_refractory_until_o <= spike_next ? (in_tick_i + REFRACTORY_INTERVAL)
                                            : in_refractory_until_i;
        out_spike_o            <= spike_next;
    end else if (out_valid_o && out_ready_i) begin
        out_valid_o <= 1'b0;
    end
end

endmodule
