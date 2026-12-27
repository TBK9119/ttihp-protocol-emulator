`default_nettype none

module fifo #(
    parameter WIDTH  = 8,
    parameter DEPTH  = 8,
    parameter ADDR_W = 3
) (
    input  wire             clk,
    input  wire             rst_n,
    input  wire             push,
    input  wire [WIDTH-1:0] wdata,
    input  wire             pop,
    output wire [WIDTH-1:0] rdata,
    output wire             full,
    output wire             empty
);
    reg [WIDTH-1:0]  mem [0:DEPTH-1];
    reg [ADDR_W-1:0] wptr, rptr;
    reg [ADDR_W:0]   count;
    integer i;

    assign empty = (count == 0);
    assign full  = (count == DEPTH);
    assign rdata = mem[rptr]; // First-Word Fall-Through (FWFT)

    wire do_push = push && !full;
    wire do_pop  = pop  && !empty;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wptr  <= 0;
            rptr  <= 0;
            count <= 0;
            for (i = 0; i < DEPTH; i = i + 1)
                mem[i] <= 0;
        end else begin
            if (do_push) begin
                mem[wptr] <= wdata;
                wptr      <= wptr + 1'b1;
            end
            if (do_pop) begin
                rptr <= rptr + 1'b1;
            end
            case ({do_push, do_pop})
                2'b10:   count <= count + 1'b1;
                2'b01:   count <= count - 1'b1;
                default: ; // Both or neither -> count unchanged
            endcase
        end
    end
endmodule