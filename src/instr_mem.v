`default_nettype none

module instr_mem #(
    parameter DEPTH  = 64,   // 2 full 32-word slots (swap to IHP 256x16 SRAM in Lesson 9)
    parameter ADDR_W = 6
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        we,
    input  wire [7:0]  addr,
    input  wire [15:0] wdata,
    output reg  [15:0] rdata
);
    reg [15:0] mem [0:DEPTH-1];
    wire [ADDR_W-1:0] idx = addr[ADDR_W-1:0];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rdata <= 16'd0;
        end else begin
            if (we)
                mem[idx] <= wdata;
            rdata <= mem[idx];
        end
    end
endmodule