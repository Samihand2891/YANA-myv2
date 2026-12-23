//Ready valid output register

/*module reservoir_lif_neuron #(
    parameter int ID_WIDTH = 10,
    parameter int STATE_WIDTH = 20,
    parameter int TICK_WIDTH = 16,
    parameter int FRAC_BITS = 10
) (
    input logic clk_i, rst_i,
    input logic in_valid_i,
    output logic in_ready_o,
    input logic [ID_WIDTH-1:0] in_id_i,
    input logic signed [STATE_WIDTH-1:0] in_membrane_i, in_current_i, in_weight_sum_i,
    input logic [TICK_WIDTH-1:0] in_tick_i, in_refractory_until_i,
    input logic [FRAC_BITS:0] syn_decay_i,

    output logic out_valid_o,
    input logic out_ready_i,
    output logic [ID_WIDTH-1:0] out_id_o,
    output logic signed [STATE_WIDTH-1:0] out_membrane_o, out_current_o,
    output logic [TICK_WIDTH-1:0] out_refractory_until_o,
    output logic out_spike_o
);


assign in_ready_o =!rst_i && !out_valid_0;

always@(posedge clk_i) begin
    if(rst_i) begin
        out_valid_o <=1'b0;
        out_ready_i <=1'b0;
        out_id_o <=1'b0;
        out_membrane_o <= 1'b0;
        out_current_o<=1'b0;
        out_refractory_until_o<=1'b0;
        out_spike_o <=1'b0
    else if (invalid_i && in_ready_o) begin
        out_valid_o            <= 1'b1;
            out_id_o               <= in_id_i;
            out_membrane_o         <= in_membrane_i;
            out_current_o          <= in_current_i;
            out_refractory_until_o <= in_refractory_until_i;
            out_spike_o            <= 1'b0;
    end
    else if (out_valid_o && out_ready_o) begin
        out_valid_o<=1'b0;
    end

    end


end

endmodule*/

// Synaptic Current decay

/*module reservoir_lif_neuron #(
    parameter int ID_WIDTH = 10,
    parameter int STATE_WIDTH = 20,
    parameter int TICK_WIDTH = 16,
    parameter int FRAC_BITS = 10
) (
    input logic clk_i, rst_i,
    input logic in_valid_i,
    output logic in_ready_o,
    input logic [ID_WIDTH-1:0] in_id_i,
    input logic signed [STATE_WIDTH-1:0] in_membrane_i, in_current_i, in_weight_sum_i,
    input logic [TICK_WIDTH-1:0] in_tick_i, in_refractory_until_i,
    input logic [FRAC_BITS:0] syn_decay_i,

    output logic out_valid_o,
    input logic out_ready_i,
    output logic [ID_WIDTH-1:0] out_id_o,
    output logic signed [STATE_WIDTH-1:0] out_membrane_o, out_current_o,
    output logic [TICK_WIDTH-1:0] out_refractory_until_o,
    output logic out_spike_o
);






always_comb begin 
    localparam int CALC_WIDTH = STATE_WIDTH + FRAC_BITS + 3;
    localparam logic signed [CALC_WIDTH-1:0] STATE_MAX =
        ({{(CALC_WIDTH-1){1'b0}}, 1'b1} << (STATE_WIDTH-1)) - 1;
    localparam logic signed [CALC_WIDTH-1:0] STATE_MIN = -STATE_MAX - 1;

    logic signed [CALC_WIDTH-1:0] product, current_sum;
    logic signed [STATE_WIDTH-1:0] next_current;

    assign product = in_current_i * $signed({1'b0, syn_decay_i});
    assign current_sum = (product >>> FRAC_BITS)
                       + $signed({{(CALC_WIDTH-STATE_WIDTH){in_weight_sum_i[STATE_WIDTH-1]}},
                                  in_weight_sum_i});

    always_comb begin
        if (current_sum > STATE_MAX)
            next_current = STATE_MAX[STATE_WIDTH-1:0];
        else if (current_sum < STATE_MIN)
            next_current = STATE_MIN[STATE_WIDTH-1:0];
        else
            next_current = current_sum[STATE_WIDTH-1:0];
    end
    
end


assign in_ready_o =!rst_i && !out_valid_0;

always@(posedge clk_i) begin
    if(rst_i) begin
        out_valid_o <=1'b0;
        out_ready_i <=1'b0;
        out_id_o <=1'b0;
        out_membrane_o <= 1'b0;
        out_current_o<=1'b0;
        out_refractory_until_o<=1'b0;
        out_spike_o <=1'b0
    else if (invalid_i && in_ready_o) begin
        out_valid_o            <= 1'b1;
            out_id_o               <= in_id_i;
            out_membrane_o         <= in_membrane_i;
            out_current_o          <= in_current_i;
            out_refractory_until_o <= in_refractory_until_i;
            out_spike_o            <= 1'b0;
    end
    else if (out_valid_o && out_ready_o) begin
        out_valid_o<=1'b0;
    end

    end


end


endmodule*/



// Code to update membrane 

module reservoir_lif_neuron #(
    parameter int ID_WIDTH = 10,
    parameter int STATE_WIDTH = 20,
    parameter int TICK_WIDTH = 16,
    parameter int FRAC_BITS = 10
) (
    input logic clk_i, rst_i,
    input logic in_valid_i,
    output logic in_ready_o,
    input logic [ID_WIDTH-1:0] in_id_i,
    input logic signed [STATE_WIDTH-1:0] in_membrane_i, in_current_i, in_weight_sum_i,
    input logic [TICK_WIDTH-1:0] in_tick_i, in_refractory_until_i,
    input logic [FRAC_BITS:0] syn_decay_i,

    output logic out_valid_o,
    input logic out_ready_i,
    output logic [ID_WIDTH-1:0] out_id_o,
    output logic signed [STATE_WIDTH-1:0] out_membrane_o, out_current_o,
    output logic [TICK_WIDTH-1:0] out_refractory_until_o,
    output logic out_spike_o
);

always_comb begin 
    localparam int CALC_WIDTH = STATE_WIDTH + FRAC_BITS + 3;
    localparam logic signed [CALC_WIDTH-1:0] STATE_MAX =
        ({{(CALC_WIDTH-1){1'b0}}, 1'b1} << (STATE_WIDTH-1)) - 1;
    localparam logic signed [CALC_WIDTH-1:0] STATE_MIN = -STATE_MAX - 1;

    logic signed [CALC_WIDTH-1:0] product, current_sum;
    logic signed [STATE_WIDTH-1:0] next_current;

    assign product = in_current_i * $signed({1'b0, syn_decay_i});
    assign current_sum = (product >>> FRAC_BITS)
                       + $signed({{(CALC_WIDTH-STATE_WIDTH){in_weight_sum_i[STATE_WIDTH-1]}},
                                  in_weight_sum_i});

    always_comb begin
        if (current_sum > STATE_MAX)
            next_current = STATE_MAX[STATE_WIDTH-1:0];
        else if (current_sum < STATE_MIN)
            next_current = STATE_MIN[STATE_WIDTH-1:0];
        else
            next_current = current_sum[STATE_WIDTH-1:0];
    end
    
end

// Test coefficients with FRAC_BITS = 10.
localparam logic [FRAC_BITS:0] MEMBRANE_DECAY = 896; // 0.875
localparam logic [FRAC_BITS:0] CURRENT_GAIN    = 384; // 0.375

logic signed [CALC_WIDTH-1:0] membrane_product;
logic signed [CALC_WIDTH-1:0] current_drive;
logic signed [CALC_WIDTH-1:0] membrane_sum;
logic signed [CALC_WIDTH-1:0] membrane_scaled;
logic signed [STATE_WIDTH-1:0] next_membrane;

assign membrane_product = in_membrane_i * $signed({1'b0, MEMBRANE_DECAY});
assign current_drive    = next_current  * $signed({1'b0, CURRENT_GAIN});
assign membrane_sum     = membrane_product + current_drive;
assign membrane_scaled  = membrane_sum >>> FRAC_BITS;

always_comb begin
    if (membrane_scaled > STATE_MAX)
        next_membrane = STATE_MAX[STATE_WIDTH-1:0];
    else if (membrane_scaled < STATE_MIN)
        next_membrane = STATE_MIN[STATE_WIDTH-1:0];
    else
        next_membrane = membrane_scaled[STATE_WIDTH-1:0];
end


assign in_ready_o =!rst_i && !out_valid_0;

always@(posedge clk_i) begin
    if(rst_i) begin
        out_valid_o <=1'b0;
        out_ready_i <=1'b0;
        out_id_o <=1'b0;
        out_membrane_o <= 1'b0;
        out_current_o<=1'b0;
        out_refractory_until_o<=1'b0;
        out_spike_o <=1'b0
    else if (invalid_i && in_ready_o) begin
        out_valid_o            <= 1'b1;
            out_id_o               <= in_id_i;
            out_membrane_o         <= in_membrane_i;
            out_current_o          <= in_current_i;
            out_refractory_until_o <= in_refractory_until_i;
            out_spike_o            <= 1'b0;
    end
    else if (out_valid_o && out_ready_o) begin
        out_valid_o<=1'b0;
    end

    end


end

endmodule