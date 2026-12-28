`default_nettype none

module crc_formal (
    input wire clk
);
    (* anyconst *) wire [7:0] d;

    reg        rst_n;
    reg        ext_valid;
    reg  [2:0] ext_subop;
    reg  [4:0] ext_arg;
    reg        tx_shift_en;
    reg        tx_shift_bit;
    wire [15:0] crc_out;
    wire        crc_ok;

    crc_engine dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .ext_valid    (ext_valid),
        .ext_subop    (ext_subop),
        .ext_arg      (ext_arg),
        .tx_shift_en  (tx_shift_en),
        .tx_shift_bit (tx_shift_bit),
        .rx_shift_en  (1'b0),
        .rx_shift_bit (1'b0),
        .crc_out      (crc_out),
        .crc_ok       (crc_ok)
    );

    reg [4:0] step = 5'd0;
    reg [7:0] saved_crc = 8'd0;

    always @(posedge clk) begin
        if (step < 5'd20) step <= step + 5'd1;
        if (step == 5'd11) saved_crc <= crc_out[7:0];
    end

    always @(*) begin
        rst_n        = (step != 5'd0);
        ext_valid    = 1'b0;
        ext_subop    = 3'b000;
        ext_arg      = 5'd0;
        tx_shift_en  = 1'b0;
        tx_shift_bit = 1'b0;

        if (step == 5'd1) begin
            ext_valid = 1'b1;
            ext_subop = 3'b000;        // CRC_RESET
        end else if (step == 5'd2) begin
            ext_valid = 1'b1;
            ext_subop = 3'b001;        // CRC_CFG: CRC-8 (01) + tx_en (1)
            ext_arg   = 5'b00101;
        end else if (step >= 5'd3 && step <= 5'd10) begin
            tx_shift_en  = 1'b1;
            tx_shift_bit = d[10 - step]; // Shift payload byte d[7:0] MSB-first
        end else if (step == 5'd11) begin
            tx_shift_en  = 1'b1;
            tx_shift_bit = crc_out[7];   // First bit of computed CRC-8
        end else if (step >= 5'd12 && step <= 5'd18) begin
            tx_shift_en  = 1'b1;
            tx_shift_bit = saved_crc[18 - step]; // Remaining 7 CRC-8 bits
        end
    end

    always @(posedge clk) begin
        // Upper unused bits must stay 0 in CRC-8 mode
        if (step >= 5'd3)
            assert (crc_out[15:8] == 8'h00);

        // Zero-residue proof: after shifting d + CRC8(d), remainder MUST be 0
        if (step == 5'd19) begin
            assert (crc_ok == 1'b1);
            assert (crc_out == 16'h0000);
        end
    end
endmodule