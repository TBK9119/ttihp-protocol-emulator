`default_nettype none

module clk_div (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        en,         // 1 = running, 0 = paused/reset counter
    input  wire [15:0] div_int,    // Integer part (>= 1; 0 is treated as 1)
    input  wire [7:0]  div_frac,   // Fractional part in 1/256ths
    output wire        tick        // 1-cycle clock-enable pulse
);
    reg [15:0] cnt_int;
    reg [7:0]  frac_acc;

    // Guard against div_int == 0 so (eff_int - 1) never underflows
    wire [15:0] eff_int = (div_int == 16'd0) ? 16'd1 : div_int;

    // 9-bit addition captures overflow in carry bit [8]
    wire [8:0]  frac_sum  = {1'b0, frac_acc} + {1'b0, div_frac};
    wire        carry     = frac_sum[8];
    wire [7:0]  next_frac = frac_sum[7:0];

    assign tick = en && (cnt_int == 16'd0);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt_int  <= 16'd0;
            frac_acc <= 8'd0;
        end else if (!en) begin
            cnt_int  <= 16'd0;
            frac_acc <= 8'd0;
        end else if (cnt_int == 16'd0) begin
            frac_acc <= next_frac;
            cnt_int  <= (eff_int - 16'd1) + {15'd0, carry};
        end else begin
            cnt_int  <= cnt_int - 16'd1;
        end
    end
endmodule