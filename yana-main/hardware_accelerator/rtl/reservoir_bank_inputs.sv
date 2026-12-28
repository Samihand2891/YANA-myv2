module ReservoirBankInputs#(parameter VENDOR ="generic" , parameter ADDR_WIDTH =4 , parameter SUM_WIDTH =31 )
(   input  logic clk_i,
    input  logic rst_i,

    
    output logic initialized_o,

    // Destination and weight from a resolved synaptic event.
    input  logic                         add_valid_i,
    output logic                         add_ready_o,
    input  logic [ADDR_WIDTH-1:0]        add_addr_i,
    input  logic signed [SUM_WIDTH-1:0] add_weight_i,

    
    input  logic                  consume_valid_i,
    output logic                  consume_ready_o,
    input  logic [ADDR_WIDTH-1:0] consume_addr_i,

    
    output logic                         sum_valid_o,
    input  logic                         sum_ready_i,
    output logic signed [SUM_WIDTH-1:0] sum_o,

 
    input  logic swap_valid_i,
    input  logic tick_drained_i,
    output logic swap_ready_o,

    output logic bank_select_o);


    localparam ENTRY_WIDTH = SUM_WIDTH +1 ;

    typedef enum logic [2:0] {  
        CLEAR_BANKS,
        IDLE,
        ADD_READ,
        ADD_WRITE,
        CONSUME_READ,
        CONSUME_RETURN
        } state_t;


    state_t , state_q;

    logic [ADDR_WIDTH-1:0] clear_addr_q;
    logic [ADDR_WIDTH-1:0] addr_q;
    logic signed [SUM_WIDTH-1:0] weight_q;

    logic a_we, a_re, b_we, b_re;
    logic [ADDR_WIDTH-1:0] a_waddr, b_waddr;
    logic [ENTRY_WIDTH-1:0] a_din, b_din;
    wire  [ENTRY_WIDTH-1:0] a_dout, b_dout;
    wire awake;

    logic signed [SUM_WIDTH-1:0] previous_sum;
    logic signed [SUM_WIDTH-1:0] updated_sum;
    logic swap_pending;

    DualPortRamSimplePingPong #(
        .VENDOR(VENDOR),
        .RAM_WIDTH(ENTRY_WIDTH),
        .RAM_ADDR_BITS(ADDR_WIDTH),
        .INIT_MEM_FILE("")
    ) u_banks (
        .clk_i(clk_i),
        .select_i(bank_select_o),

        .port_a_we_i(a_we),
        .port_a_waddr_i(a_waddr),
        .port_a_data_in(a_din),
        .port_a_re_i(a_re),
        .port_a_raddr_i(addr_q),
        .port_a_data_out(a_dout),

        .port_b_we_i(b_we),
        .port_b_waddr_i(b_waddr),
        .port_b_data_in(b_din),
        .port_b_re_i(b_re),
        .port_b_raddr_i(addr_q),
        .port_b_data_out(b_dout),

        .sleep_i(1'b0),
        .awake_o(awake)
    );


    assign initalized_o = (state_q != CLEAR_BANKS) && !rst_i;
    assign swap_pending = tick_drained_i && swap_valid_i;


    assign swap_ready_o =
        initialized_o && awake && (state_q == IDLE) &&
        tick_drained_i;

    assign add_ready_o =
        initialized_o && awake && (state_q == IDLE) &&
        !swap_pending;


    assign consume_ready_o =
        initialized_o && awake && (state_q == IDLE) &&
        !swap_pending && !add_valid_i;

    assign previous_sum =
        a_dout[0] ? $signed(a_dout[ENTRY_WIDTH-1 : 1]) : '0;

    assign updated_sum = previous_sum + weight_q;


    always_comb begin : 
        a_we = 1'b0;
        a_re = 1'b0;
        b_we = 1'b0;
        b_re = 1'b0;

        a_waddr = addr_q;
        b_waddr = addr_q;
        a_din = '0;
        b_din = '0;

        if (!rst_i) begin
            case (state_q)
                CLEAR_BANKS: begin
                    // Ports target opposite banks, clearing both in parallel.
                    a_we = awake;
                    b_we = awake;
                    a_waddr = clear_addr_q;
                    b_waddr = clear_addr_q;
                end

                ADD_READ: begin
                    a_re = 1'b1;
                end

                ADD_WRITE: begin
                    a_we = 1'b1;
                    a_din = {updated_sum, 1'b1};
                end

                CONSUME_READ: begin
                    b_re = 1'b1;
                end

                CONSUME_RETURN: begin
                    // Read completed on the preceding clock.
                    b_we = 1'b1;
                    b_din = '0;
                end

                default: begin
                end
            endcase
        end


        
    end

    always_ff @( posedge clk_i ) begin : 
        if (rst_i) begin
            state_q       <= CLEAR_BANKS;
            clear_addr_q  <= '0;
            addr_q        <= '0;
            weight_q      <= '0;
            bank_select_o <= 1'b0;
            sum_valid_o   <= 1'b0;
            sum_o         <= '0;
        end else begin
            case (state_q)
                CLEAR_BANKS: begin
                    if (awake) begin
                        if (&clear_addr_q) begin
                            state_q <= IDLE;
                        end else begin
                            clear_addr_q <= clear_addr_q + 1'b1;
                        end
                    end
                end

                IDLE: begin
                    if (swap_valid_i && swap_ready_o) begin
                        bank_select_o <= ~bank_select_o;
                    end else if (add_valid_i && add_ready_o) begin
                        addr_q   <= add_addr_i;
                        weight_q <= add_weight_i;
                        state_q  <= ADD_READ;
                    end else if (consume_valid_i && consume_ready_o) begin
                        addr_q  <= consume_addr_i;
                        state_q <= CONSUME_READ;
                    end
                end

                ADD_READ: begin
                    state_q <= ADD_WRITE;
                end

                ADD_WRITE: begin
                    state_q <= IDLE;
                end

                CONSUME_READ: begin
                    state_q <= CONSUME_RETURN;
                end

                CONSUME_RETURN: begin
                    if (!sum_valid_o) begin
                        sum_o <= b_dout[0]
                            ? $signed(b_dout[ENTRY_WIDTH-1:1])
                            : '0;
                        sum_valid_o <= 1'b1;
                    end else if (sum_ready_i) begin
                        sum_valid_o <= 1'b0;
                        state_q <= IDLE;
                    end
                end

                default: begin
                    state_q <= CLEAR_BANKS;
                    clear_addr_q <= '0;
                end
            endcase
        end

        
    end




    

endmodule