`default_nettype none

module host_spi (
    input  wire        clk,
    input  wire        rst_n,

    // External SPI pins (from ui_in[1..3] and uo_out[0])
    input  wire        sclk_in,
    input  wire        mosi_in,
    input  wire        cs_n_in,
    output wire        miso_out,

    // Instruction memory write port
    output reg         imem_we,
    output reg  [7:0]  imem_addr,
    output reg  [15:0] imem_wdata,

    // Configuration registers
    output reg  [15:0] div_int,
    output reg  [7:0]  div_frac,
    output reg         shift_dir,
    output reg  [1:0]  side_bits,
    output reg  [2:0]  side_base,
    output reg  [2:0]  out_base,
    output reg  [2:0]  in_base,
    output reg  [2:0]  set_base,
    output reg  [2:0]  jmp_pin,
    output reg  [4:0]  wrap_top,
    output reg  [4:0]  wrap_bot,

    // FIFO & CRC status bridge
    output reg         tx_push,
    output reg  [7:0]  tx_wdata,
    output reg         rx_pop,
    input  wire [7:0]  rx_rdata,
    input  wire [15:0] crc_out
);
    // 2-FF synchronizers (+ 1 extra stage on sclk for edge detection)
    reg [2:0] sclk_sync;
    reg [1:0] mosi_sync, cs_n_sync;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sclk_sync <= 3'b000;
            mosi_sync <= 2'b00;
            cs_n_sync <= 2'b11;
        end else begin
            sclk_sync <= {sclk_sync[1:0], sclk_in};
            mosi_sync <= {mosi_sync[0],   mosi_in};
            cs_n_sync <= {cs_n_sync[0],   cs_n_in};
        end
    end

    wire sclk_rise = (sclk_sync[2:1] == 2'b01);
    wire sclk_fall = (sclk_sync[2:1] == 2'b10);
    wire mosi_s    = mosi_sync[1];
    wire cs_n_s    = cs_n_sync[1];

    reg [31:0] rx_shift;
    reg [15:0] tx_shift;
    reg [5:0]  bit_cnt;

    wire [31:0] rx_next = {rx_shift[30:0], mosi_s};
    assign miso_out = tx_shift[15];

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            rx_shift   <= 32'd0;
            tx_shift   <= 16'd0;
            bit_cnt    <= 6'd0;
            imem_we    <= 1'b0;
            imem_addr  <= 8'd0;
            imem_wdata <= 16'd0;
            div_int    <= 16'd1;
            div_frac   <= 8'd0;
            shift_dir  <= 1'b0;
            side_bits  <= 2'd0;
            side_base  <= 3'd0;
            out_base   <= 3'd0;
            in_base    <= 3'd0;
            set_base   <= 3'd0;
            jmp_pin    <= 3'd0;
            wrap_top   <= 5'd31;
            wrap_bot   <= 5'd0;
            tx_push    <= 1'b0;
            tx_wdata   <= 8'd0;
            rx_pop     <= 1'b0;
        end else begin
            // Single-cycle strobes default low
            imem_we <= 1'b0;
            tx_push <= 1'b0;
            rx_pop  <= 1'b0;

            if (cs_n_s) begin
                bit_cnt  <= 6'd0;
                tx_shift <= 16'd0;
            end else begin
                if (sclk_rise) begin
                    rx_shift <= rx_next;

                    // After Byte 0 (CMD) arrives, preload MISO reply for read commands
                    if (bit_cnt == 6'd7) begin
                        if (rx_next[7:0] == 8'h04) begin
                            tx_shift <= {8'h00, rx_rdata};
                            rx_pop   <= 1'b1;
                        end else if (rx_next[7:0] == 8'h05) begin
                            tx_shift <= crc_out;
                        end
                    end

                    // After all 32 bits arrive, execute write commands
                    if (bit_cnt == 6'd31) begin
                        bit_cnt <= 6'd0;
                        case (rx_next[31:24])
                            8'h01: begin // Write instruction memory
                                imem_we    <= 1'b1;
                                imem_addr  <= rx_next[23:16];
                                imem_wdata <= rx_next[15:0];
                            end
                            8'h02: begin // Write config register
                                case (rx_next[19:16])
                                    4'h0: div_int  <= rx_next[15:0];
                                    4'h1: div_frac <= rx_next[7:0];
                                    4'h2: begin
                                        set_base  <= rx_next[2:0];
                                        in_base   <= rx_next[5:3];
                                        out_base  <= rx_next[8:6];
                                        side_base <= rx_next[11:9];
                                        side_bits <= rx_next[13:12];
                                        shift_dir <= rx_next[14];
                                    end
                                    4'h3: begin
                                        wrap_bot <= rx_next[4:0];
                                        wrap_top <= rx_next[9:5];
                                        jmp_pin  <= rx_next[12:10];
                                    end
                                    default: ;
                                endcase
                            end
                            8'h03: begin // Push TX FIFO byte
                                tx_push  <= 1'b1;
                                tx_wdata <= rx_next[7:0];
                            end
                            default: ;
                        endcase
                    end else begin
                        bit_cnt <= bit_cnt + 6'd1;
                    end
                end else if (sclk_fall && bit_cnt >= 6'd17) begin
                    tx_shift <= {tx_shift[14:0], 1'b0};
                end
            end
        end
    end
endmodule