`default_nettype none

module crc_engine (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        ext_valid,
    input  wire [2:0]  ext_subop,
    input  wire [4:0]  ext_arg,
    input  wire        tx_shift_en,
    input  wire        tx_shift_bit,
    input  wire        rx_shift_en,
    input  wire        rx_shift_bit,
    output reg  [15:0] crc_out,
    output wire        crc_ok
);
    reg       crc_tx_en;
    reg       crc_rx_en;
    reg [1:0] poly_sel;

    reg [15:0] poly, mask;
    reg        msb_bit;

    always @(*) begin
        case (poly_sel)
            2'b00: begin poly = 16'h0005; mask = 16'h001F; msb_bit = crc_out[4];  end // CRC-5 (USB)
            2'b01: begin poly = 16'h0007; mask = 16'h00FF; msb_bit = crc_out[7];  end // CRC-8 (SMBus)
            2'b10: begin poly = 16'h4599; mask = 16'h7FFF; msb_bit = crc_out[14]; end // CRC-15 (CAN)
            2'b11: begin poly = 16'h1021; mask = 16'hFFFF; msb_bit = crc_out[15]; end // CRC-16-CCITT
        endcase
    end

    wire        bit_en   = (crc_tx_en && tx_shift_en) || (crc_rx_en && rx_shift_en);
    wire        bit_val  = (crc_tx_en && tx_shift_en) ? tx_shift_bit : rx_shift_bit;
    wire        feedback = bit_val ^ msb_bit;
    wire [15:0] shifted  = {crc_out[14:0], 1'b0} & mask;
    wire [15:0] next_crc = feedback ? (shifted ^ poly) : shifted;

    assign crc_ok = ((crc_out & mask) == 16'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            crc_out   <= 16'd0;
            crc_tx_en <= 1'b0;
            crc_rx_en <= 1'b0;
            poly_sel  <= 2'b01; // Default CRC-8
        end else begin
            if (ext_valid && ext_subop == 3'b000) begin        // EXT CRC_RESET
                crc_out <= ext_arg[0] ? mask : 16'd0;
            end else if (ext_valid && ext_subop == 3'b001) begin // EXT CRC_CFG
                crc_tx_en <= ext_arg[0];
                crc_rx_en <= ext_arg[1];
                poly_sel  <= ext_arg[3:2];
            end else if (bit_en) begin
                crc_out <= next_crc;
            end
        end
    end
endmodule