`default_nettype none

module bit_stuffer (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       ext_valid,
    input  wire [2:0] ext_subop,
    input  wire [4:0] ext_arg,

    // TX path
    input  wire       tx_shift_en,   // Real bit shifted by OUT
    input  wire       tx_stuff_ack,  // Stuffed bit sent while OUT stalled
    input  wire       tx_bit,
    output wire       stuff_stall,
    output wire       stuff_bit,

    // RX path
    input  wire       rx_sample_en,  // Every IN tick (real or stuffed bit)
    input  wire       rx_bit,
    output wire       destuff_drop,
    output reg        stuff_err
);
    reg       stuff_en;
    reg [1:0] mode;                  // 00=HDLC(5 ones), 01=CAN(5 same), 10=USB(6 ones)
    reg [2:0] tx_cnt, rx_cnt;
    reg       tx_last, rx_last;

    wire [2:0] limit      = (mode == 2'b10) ? 3'd6 : 3'd5;
    wire       can_mode   = (mode == 2'b01);
    wire       exp_rx_bit = can_mode ? ~rx_last : 1'b0;

    assign stuff_stall  = stuff_en && (tx_cnt == limit);
    assign stuff_bit    = can_mode ? ~tx_last : 1'b0;
    assign destuff_drop = stuff_en && (rx_cnt == limit);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            stuff_en  <= 1'b0;
            mode      <= 2'b00;
            tx_cnt    <= 3'd0;
            rx_cnt    <= 3'd0;
            tx_last   <= 1'b0;
            rx_last   <= 1'b0;
            stuff_err <= 1'b0;
        end else if (ext_valid && ext_subop == 3'b010) begin // EXT STUFF_CFG
            stuff_en  <= ext_arg[0];
            mode      <= ext_arg[2:1];
            tx_cnt    <= 3'd0;
            rx_cnt    <= 3'd0;
            stuff_err <= 1'b0;
        end else if (stuff_en) begin
            // TX run-length tracker
            if (tx_stuff_ack) begin
                tx_cnt  <= can_mode ? 3'd1 : 3'd0;
                tx_last <= stuff_bit;
            end else if (tx_shift_en) begin
                tx_last <= tx_bit;
                if (can_mode)
                    tx_cnt <= (tx_cnt == 3'd0 || tx_bit != tx_last) ? 3'd1 : (tx_cnt + 3'd1);
                else
                    tx_cnt <= tx_bit ? (tx_cnt + 3'd1) : 3'd0;
            end

            // RX run-length tracker + violation detector
            if (rx_sample_en) begin
                if (destuff_drop) begin
                    if (rx_bit != exp_rx_bit)
                        stuff_err <= 1'b1;
                    rx_cnt  <= can_mode ? 3'd1 : 3'd0;
                    rx_last <= rx_bit;
                end else begin
                    rx_last <= rx_bit;
                    if (can_mode)
                        rx_cnt <= (rx_cnt == 3'd0 || rx_bit != rx_last) ? 3'd1 : (rx_cnt + 3'd1);
                    else
                        rx_cnt <= rx_bit ? (rx_cnt + 3'd1) : 3'd0;
                end
            end
        end
    end
endmodule