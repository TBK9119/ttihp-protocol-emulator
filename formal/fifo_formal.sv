`default_nettype none

module fifo_formal (
    input wire       clk,
    input wire       rst_n,
    input wire       push,
    input wire [7:0] wdata,
    input wire       pop
);
    wire [7:0] rdata;
    wire       full, empty;

    fifo dut (
        .clk   (clk),
        .rst_n (rst_n),
        .push  (push),
        .wdata (wdata),
        .pop   (pop),
        .rdata (rdata),
        .full  (full),
        .empty (empty)
    );

    reg f_past_valid = 1'b0;
    always @(posedge clk) f_past_valid <= 1'b1;

    // Start in reset on cycle 0, then stay out of reset
    always @(*) begin
        if (!f_past_valid) assume (!rst_n);
        else               assume (rst_n);
    end

    // Golden shadow queue model
    reg [7:0] ref_mem [0:7];
    reg [2:0] ref_wptr, ref_rptr;
    reg [3:0] ref_cnt;

    wire do_push = push && !full;
    wire do_pop  = pop  && !empty;

    always @(posedge clk) begin
        if (!rst_n) begin
            ref_wptr <= 3'd0;
            ref_rptr <= 3'd0;
            ref_cnt  <= 4'd0;
        end else begin
            if (do_push) begin
                ref_mem[ref_wptr] <= wdata;
                ref_wptr <= ref_wptr + 3'd1;
            end
            if (do_pop) begin
                ref_rptr <= ref_rptr + 3'd1;
            end
            case ({do_push, do_pop})
                2'b10: ref_cnt <= ref_cnt + 4'd1;
                2'b01: ref_cnt <= ref_cnt - 4'd1;
                default: ;
            endcase
        end
    end

    // Safety assertions (must hold on EVERY reachable cycle)
    always @(posedge clk) begin
        if (f_past_valid && rst_n) begin
            assert (!(full && empty));
            assert (ref_cnt <= 4'd8);
            assert (empty == (ref_cnt == 4'd0));
            assert (full  == (ref_cnt == 4'd8));
            if (!empty)
                assert (rdata == ref_mem[ref_rptr]);

            // Cover: prove the FIFO can actually fill up and drain back to empty
            cover (full);
            cover (ref_cnt == 4'd0 && $past(ref_cnt) == 4'd1);
        end
    end
endmodule