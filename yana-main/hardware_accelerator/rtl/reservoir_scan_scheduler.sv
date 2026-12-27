module ReservoirScanScheduler #(
  parameter int ID_WIDTH = 10,
  parameter int NEURON_COUNT = 4
) (
  input  logic                clk_i,
  input  logic                rst_i,
  input  logic                start_valid_i,
  output logic                start_ready_o,
  output logic                id_valid_o,
  input  logic                id_ready_i,
  output logic [ID_WIDTH-1:0] id_o,
  input  logic                commit_i,
  output logic                busy_o,
  output logic                done_o
);
  typedef enum logic [1:0] {IDLE, ISSUE, WAIT_COMMIT} state_t;
  state_t state_q;
  logic [ID_WIDTH-1:0] id_q;

  localparam logic [ID_WIDTH-1:0] LAST_ID =
      ID_WIDTH'(NEURON_COUNT - 1);

  assign start_ready_o = !rst_i && (state_q == IDLE);
  assign id_valid_o    = !rst_i && (state_q == ISSUE);
  assign id_o          = id_q;
  assign busy_o        = (state_q != IDLE);

  always_ff @(posedge clk_i) begin
    if (rst_i) begin
      state_q <= IDLE;
      id_q    <= '0;
      done_o  <= 1'b0;
    end else begin
      done_o <= 1'b0;

      case (state_q)
        IDLE: if (start_valid_i && start_ready_o) begin
          id_q    <= '0;
          state_q <= ISSUE;
        end

        ISSUE: if (id_valid_o && id_ready_i)
          state_q <= WAIT_COMMIT;

        WAIT_COMMIT: if (commit_i) begin
          if (id_q == LAST_ID) begin
            done_o  <= 1'b1;
            state_q <= IDLE;
          end else begin
            id_q    <= id_q + 1'b1;
            state_q <= ISSUE;
          end
        end

        default: state_q <= IDLE;
      endcase
    end
  end
endmodule