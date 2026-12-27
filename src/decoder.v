`default_nettype none

module decoder (
    input  wire [15:0] instr,
    input  wire [1:0]  side_bits,   // 0, 1, or 2 bits used for side-set
    output wire [2:0]  opcode,      // 000=JMP .. 111=EXT
    output reg  [1:0]  side_val,    // Pin values for side-set
    output reg  [4:0]  delay_val,   // Extra idle ticks (0..31)
    output wire [2:0]  arg_hi,      // instr[7:5]: sub-op / condition / dest
    output wire [4:0]  arg_lo       // instr[4:0]: address / count / immediate
);
    assign opcode = instr[15:13];
    assign arg_hi = instr[7:5];
    assign arg_lo = instr[4:0];

    always @(*) begin
        // Defaults prevent accidental latches
        side_val  = 2'b00;
        delay_val = 5'd0;

        case (side_bits)
            2'd0: begin
                side_val  = 2'b00;
                delay_val = instr[12:8];            // 5-bit delay (0..31)
            end
            2'd1: begin
                side_val  = {1'b0, instr[12]};      // 1-bit side-set
                delay_val = {1'b0, instr[11:8]};    // 4-bit delay (0..15)
            end
            default: begin                          // 2-bit side-set
                side_val  = instr[12:11];
                delay_val = {2'b00, instr[10:8]};   // 3-bit delay (0..7)
            end
        endcase
    end
endmodule