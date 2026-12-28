`default_nettype none

module bit_stuffer_formal (
    input wire clk,
    input wire rand_en,
    input wire rand_bit
);
    reg        rst_n;
    reg        ext_valid;
    reg  [2:0] ext_subop;
    reg  [4:0] ext_arg;

    wire       stuff_stall;
    wire       stuff_bit;
    wire       destuff_drop;
    wire       stuff_err;

    reg  [4:0] step = 5'd0;
    always @(posedge clk) begin
        if (step < 5'd24) step <= step + 5'd1;
    end

    always @(*) begin
        rst_n     = (step != 5'd0);
        ext_valid = (step == 5'd1);
        ext_subop = 3'b010;    // STUFF_CFG
        ext_arg   = 5'b00011;  // mode=01 (CAN: 5 identical), stuff_en=1
    end

    // Mirror exact src/project.v handshake when shifting a bit
    wire active       = (step >= 5'd2) && rand_en;
    wire tx_shift_en  = active && !stuff_stall;
    wire tx_stuff_ack = active &&  stuff_stall;
    wire wire_bit     = stuff_stall ? stuff_bit : rand_bit;

    bit_stuffer dut (
        .clk          (clk),
        .rst_n        (rst_n),
        .ext_valid    (ext_valid),
        .ext_subop    (ext_subop),
        .ext_arg      (ext_arg),
        .tx_shift_en  (tx_shift_en),
        .tx_stuff_ack (tx_stuff_ack),
        .tx_bit       (rand_bit),
        .stuff_stall  (stuff_stall),
        .stuff_bit    (stuff_bit),
        .rx_sample_en (1'b0),
        .rx_bit       (1'b0),
        .destuff_drop (destuff_drop),
        .stuff_err    (stuff_err)
    );

    // Independent wire monitor counting consecutive identical bits on PIO0
    reg       wire_seen = 1'b0;
    reg       wire_last = 1'b0;
    reg [3:0] wire_run  = 4'd0;

    always @(posedge clk) begin
        if (!rst_n) begin
            wire_seen <= 1'b0;
            wire_last <= 1'b0;
            wire_run  <= 4'd0;
        end else if (active) begin
            if (!wire_seen || (wire_bit != wire_last)) begin
                wire_seen <= 1'b1;
                wire_last <= wire_bit;
                wire_run  <= 4'd1;
            end else begin
                wire_run  <= wire_run + 4'd1;
            end
        end
    end

    always @(posedge clk) begin
        if (step >= 5'd2) begin
            // ISO 11898 CAN rule: NEVER 6 identical consecutive bits on the wire
            assert (wire_run <= 4'd5);
            // Cover: prove stuffing actually triggers on a real trace
            cover (tx_stuff_ack);
        end
    end
endmodule