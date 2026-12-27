`default_nettype none

module proto_core (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        en,
    input  wire        tick,

    // Instruction memory interface (32-word active slot)
    output reg  [4:0]  pc,
    output reg  [4:0]  next_pc,
    input  wire [15:0] instr,

    // Runtime pin & timing configuration
    input  wire [1:0]  side_bits,
    input  wire [2:0]  side_base,
    input  wire [2:0]  out_base,
    input  wire [2:0]  in_base,
    input  wire [2:0]  set_base,
    input  wire [2:0]  jmp_pin,
    input  wire [4:0]  wrap_top,
    input  wire [4:0]  wrap_bot,
    input  wire        shift_dir,     // 0 = LSB-first (UART), 1 = MSB-first (SPI/I2C)

    // TX / RX FIFO interfaces
    input  wire [7:0]  tx_data,
    input  wire        tx_empty,
    output wire        tx_pop,
    output wire [7:0]  rx_data,
    input  wire        rx_full,
    output wire        rx_push,

    // Option A (EXT: CRC + Bit-Stuffing) hookups for Lesson 5C
    input  wire [7:0]  crc_in,
    input  wire        stuff_stall,
    input  wire        destuff_drop,
    output wire        tx_shift_en,
    output wire        tx_shift_bit,
    output wire        rx_shift_en,
    output wire        rx_shift_bit,
    output wire        ext_valid,
    output wire [2:0]  ext_subop,
    output wire [4:0]  ext_arg,

    // Physical 8-bit Protocol I/O bus (maps to uio[7:0])
    input  wire [7:0]  pio_in,
    output reg  [7:0]  pio_out,
    output reg  [7:0]  pio_oe,
    output reg         irq_pulse
);
    // 1. Decode current 16-bit instruction (from Lesson 5A)
    wire [2:0] opcode;
    wire [1:0] side_val;
    wire [4:0] delay_val;
    wire [2:0] arg_hi;
    wire [4:0] arg_lo;

    decoder u_dec (
        .instr     (instr),
        .side_bits (side_bits),
        .opcode    (opcode),
        .side_val  (side_val),
        .delay_val (delay_val),
        .arg_hi    (arg_hi),
        .arg_lo    (arg_lo)
    );

    // 2. Core registers
    reg [4:0] delay_cnt;
    reg [7:0] reg_x, reg_y;
    reg [7:0] osr, isr;
    reg [3:0] osr_cnt, isr_cnt;
    reg [7:0] pio_in_prev;

    // 3. WAIT & JMP condition evaluation (combinational)
    wire wait_now  = pio_in[arg_lo[2:0]];
    wire wait_prev = pio_in_prev[arg_lo[2:0]];
    reg  wait_met;

    always @(*) begin
        case (arg_hi[1:0])
            2'b00:   wait_met = (wait_now == arg_hi[2]);      // Level 0 or 1
            2'b01:   wait_met = (!wait_prev && wait_now);     // Rising edge
            2'b10:   wait_met = (wait_prev && !wait_now);     // Falling edge
            default: wait_met = 1'b1;
        endcase
    end

    reg jmp_taken;
    always @(*) begin
        case (arg_hi)
            3'b000: jmp_taken = 1'b1;                         // Always
            3'b001: jmp_taken = (reg_x == 8'd0);              // !X
            3'b010: jmp_taken = (reg_x != 8'd0);              // X-- (post-dec)
            3'b011: jmp_taken = (reg_y == 8'd0);              // !Y
            3'b100: jmp_taken = (reg_y != 8'd0);              // Y-- (post-dec)
            3'b101: jmp_taken = (reg_x != reg_y);             // X != Y
            3'b110: jmp_taken = pio_in[jmp_pin];              // PIN
            3'b111: jmp_taken = (osr_cnt < 4'd8);             // !OSR_EMPTY
        endcase
    end

    // 4. Stall & step control
    wire is_pull = (opcode == 3'b100) && (arg_hi[2] == 1'b0);
    wire is_push = (opcode == 3'b100) && (arg_hi[2] == 1'b1);

    reg stall;
    always @(*) begin
        stall = 1'b0;
        if (opcode == 3'b001 && !wait_met)
            stall = 1'b1;
        else if (opcode == 3'b011 && stuff_stall)
            stall = 1'b1;
        else if (is_pull && arg_hi[0] && tx_empty)
            stall = 1'b1;
        else if (is_push && arg_hi[0] && rx_full)
            stall = 1'b1;
    end

    wire exec_en   = en && tick && (delay_cnt == 5'd0);
    wire step_done = exec_en && !stall;

    // Next-PC logic (supports zero-cycle wrap_top -> wrap_bot loops)
    always @(*) begin
        if (!step_done)
            next_pc = pc;
        else if (opcode == 3'b000 && jmp_taken)
            next_pc = arg_lo;
        else if (pc == wrap_top)
            next_pc = wrap_bot;
        else
            next_pc = pc + 5'd1;
    end

    // MOV source mux + optional invert
    reg [7:0] mov_src;
    always @(*) begin
        case (arg_lo[2:0])
            3'b000:  mov_src = reg_x;
            3'b001:  mov_src = reg_y;
            3'b010:  mov_src = osr;
            3'b011:  mov_src = isr;
            3'b100:  mov_src = pio_in;
            default: mov_src = 8'd0;
        endcase
    end
    wire [7:0] mov_val = arg_lo[3] ? ~mov_src : mov_src;

    // 5. Output strobes to FIFOs and Option A helper
    wire out_bit     = shift_dir ? osr[7] : osr[0];
    wire in_bit      = pio_in[in_base];

    assign tx_pop       = step_done && is_pull && !tx_empty;
    assign rx_push      = step_done && is_push && !rx_full;
    assign rx_data      = isr;
    assign tx_shift_en  = step_done && (opcode == 3'b011);
    assign tx_shift_bit = out_bit;
    assign rx_shift_en  = step_done && (opcode == 3'b010) && !destuff_drop;
    assign rx_shift_bit = in_bit;
    assign ext_valid    = step_done && (opcode == 3'b111);
    assign ext_subop    = arg_hi;
    assign ext_arg      = arg_lo;

    // 6. Sequential state updates (single 60 MHz clock + async rst_n)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc          <= 5'd0;
            delay_cnt   <= 5'd0;
            reg_x       <= 8'd0;
            reg_y       <= 8'd0;
            osr         <= 8'd0;
            isr         <= 8'd0;
            osr_cnt     <= 4'd8;
            isr_cnt     <= 4'd0;
            pio_in_prev <= 8'd0;
            pio_out     <= 8'd0;
            pio_oe      <= 8'd0;
            irq_pulse   <= 1'b0;
        end else begin
            irq_pulse <= 1'b0;

            if (!en) begin
                pc        <= wrap_bot;
                delay_cnt <= 5'd0;
            end else if (tick) begin
                pio_in_prev <= pio_in;

                if (delay_cnt != 5'd0) begin
                    delay_cnt <= delay_cnt - 5'd1;
                end else if (step_done) begin
                    pc        <= next_pc;
                    delay_cnt <= delay_val;

                    case (opcode)
                        3'b000: begin // JMP (post-decrement X-- / Y--)
                            if (arg_hi == 3'b010) reg_x <= reg_x - 8'd1;
                            if (arg_hi == 3'b100) reg_y <= reg_y - 8'd1;
                        end

                        3'b010: begin // IN: shift 1 bit into ISR
                            if (!destuff_drop) begin
                                isr     <= shift_dir ? {isr[6:0], in_bit} : {in_bit, isr[7:1]};
                                isr_cnt <= (isr_cnt < 4'd8) ? (isr_cnt + 4'd1) : 4'd8;
                            end
                        end

                        3'b011: begin // OUT: shift 1 bit out of OSR
                            if (arg_hi == 3'b001)
                                pio_oe[out_base]  <= out_bit;  // Open-drain I2C mode
                            else
                                pio_out[out_base] <= out_bit;  // Normal drive mode
                            osr     <= shift_dir ? {osr[6:0], 1'b0} : {1'b0, osr[7:1]};
                            osr_cnt <= (osr_cnt < 4'd8) ? (osr_cnt + 4'd1) : 4'd8;
                        end

                        3'b100: begin // PUSH / PULL
                            if (is_pull) begin
                                osr     <= tx_empty ? reg_x : tx_data;
                                osr_cnt <= 4'd0;
                            end else begin
                                isr     <= 8'd0;
                                isr_cnt <= 4'd0;
                            end
                        end

                        3'b101: begin // MOV
                            case (arg_hi)
                                3'b000: reg_x   <= mov_val;
                                3'b001: reg_y   <= mov_val;
                                3'b010: begin osr <= mov_val; osr_cnt <= 4'd0; end
                                3'b011: begin isr <= mov_val; isr_cnt <= 4'd0; end
                                3'b100: pio_out <= mov_val;
                                3'b101: pio_oe  <= mov_val;
                                default: ;
                            endcase
                        end

                        3'b110: begin // SET
                            case (arg_hi)
                                3'b000: pio_out[set_base] <= arg_lo[0];
                                3'b001: pio_oe[set_base]  <= arg_lo[0];
                                3'b010: reg_x             <= {3'd0, arg_lo};
                                3'b011: reg_y             <= {3'd0, arg_lo};
                                3'b100: irq_pulse         <= 1'b1;
                                3'b101: pio_oe[4:0]       <= arg_lo;
                                default: ;
                            endcase
                        end

                        3'b111: begin // EXT (CRC_LOAD copies crc_in -> OSR)
                            if (arg_hi == 3'b011) begin
                                osr     <= crc_in;
                                osr_cnt <= 4'd0;
                            end
                        end

                        default: ;
                    endcase

                    // Simultaneous side-set pins (overrides cleanly on same edge)
                    if (side_bits >= 2'd1)
                        pio_out[side_base] <= side_val[0];
                    if (side_bits >= 2'd2)
                        pio_out[side_base + 3'd1] <= side_val[1];
                end
            end
        end
    end
endmodule