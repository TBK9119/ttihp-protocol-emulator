`default_nettype none

module tt_um_tbk9119_proto_emu (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (1=output, 0=input)
    input  wire       ena,      // Always 1 when powered
    input  wire       clk,      // 60 MHz clock
    input  wire       rst_n     // Active-low async reset
);
    // Dedicated input pin mapping
    wire       mode_load = ui_in[0];
    wire       cmd_sclk  = ui_in[1];
    wire       cmd_mosi  = ui_in[2];
    wire       cmd_cs_n  = ui_in[3];
    wire       core_en   = ui_in[4];
    wire [2:0] slot_sel  = ui_in[7:5];
    wire       core_run  = core_en && !mode_load;

    // Interconnect wires
    wire        tick;
    wire        cmd_miso;
    wire        host_imem_we;
    wire [7:0]  host_imem_addr;
    wire [15:0] host_imem_wdata;
    wire [15:0] instr_rdata;

    wire [15:0] div_int;
    wire [7:0]  div_frac;
    wire        shift_dir;
    wire [1:0]  side_bits;
    wire [2:0]  side_base, out_base, in_base, set_base, jmp_pin;
    wire [4:0]  wrap_top, wrap_bot;

    wire [4:0]  pc, next_pc;
    wire        host_tx_push, core_tx_pop, tx_fifo_full, tx_fifo_empty;
    wire [7:0]  host_tx_wdata, tx_fifo_rdata;
    wire        core_rx_push, host_rx_pop, rx_fifo_full, rx_fifo_empty;
    wire [7:0]  core_rx_data, rx_fifo_rdata;

    wire        tx_shift_en, tx_shift_bit, rx_shift_en, rx_shift_bit;
    wire        ext_valid;
    wire [2:0]  ext_subop;
    wire [4:0]  ext_arg;
    wire [15:0] crc_out;
    wire        crc_ok;
    wire        stuff_stall, stuff_bit, destuff_drop, stuff_err;
    wire out_stuff_active = stuff_stall && (instr_rdata[15:13] == 3'b011);
    wire [7:0]  pio_out, pio_oe;
    wire        irq_pulse;

    // 1. Host SPI bridge (2-FF synchronized into 60 MHz clk)
    host_spi u_host_spi (
        .clk        (clk),
        .rst_n      (rst_n),
        .sclk_in    (cmd_sclk),
        .mosi_in    (cmd_mosi),
        .cs_n_in    (cmd_cs_n),
        .miso_out   (cmd_miso),
        .imem_we    (host_imem_we),
        .imem_addr  (host_imem_addr),
        .imem_wdata (host_imem_wdata),
        .div_int    (div_int),
        .div_frac   (div_frac),
        .shift_dir  (shift_dir),
        .side_bits  (side_bits),
        .side_base  (side_base),
        .out_base   (out_base),
        .in_base    (in_base),
        .set_base   (set_base),
        .jmp_pin    (jmp_pin),
        .wrap_top   (wrap_top),
        .wrap_bot   (wrap_bot),
        .tx_push    (host_tx_push),
        .tx_wdata   (host_tx_wdata),
        .rx_pop     (host_rx_pop),
        .rx_rdata   (rx_fifo_rdata),
        .crc_out    (crc_out)
    );

    // 2. Instruction Memory (Host writes when mode_load=1; Core fetches next_pc when running)
    wire [7:0] imem_addr = mode_load ? host_imem_addr : {slot_sel, next_pc};
    wire       imem_we   = mode_load && host_imem_we;

    instr_mem u_imem (
        .clk   (clk),
        .rst_n (rst_n),
        .we    (imem_we),
        .addr  (imem_addr),
        .wdata (host_imem_wdata),
        .rdata (instr_rdata)
    );

    // 3. Fractional 16.8 Clock Divider
    clk_div u_clk_div (
        .clk      (clk),
        .rst_n    (rst_n),
        .en       (core_run),
        .div_int  (div_int),
        .div_frac (div_frac),
        .tick     (tick)
    );

    // 4. TX & RX 8-Byte FIFOs
    fifo u_tx_fifo (
        .clk   (clk),
        .rst_n (rst_n),
        .push  (host_tx_push),
        .wdata (host_tx_wdata),
        .pop   (core_tx_pop),
        .rdata (tx_fifo_rdata),
        .full  (tx_fifo_full),
        .empty (tx_fifo_empty)
    );

    fifo u_rx_fifo (
        .clk   (clk),
        .rst_n (rst_n),
        .push  (core_rx_push),
        .wdata (core_rx_data),
        .pop   (host_rx_pop),
        .rdata (rx_fifo_rdata),
        .full  (rx_fifo_full),
        .empty (rx_fifo_empty)
    );

    // 5. Execution Core (instantiates decoder internally)
    proto_core u_core (
        .clk          (clk),
        .rst_n        (rst_n),
        .en           (core_run),
        .tick         (tick),
        .pc           (pc),
        .next_pc      (next_pc),
        .instr        (instr_rdata),
        .side_bits    (side_bits),
        .side_base    (side_base),
        .out_base     (out_base),
        .in_base      (in_base),
        .set_base     (set_base),
        .jmp_pin      (jmp_pin),
        .wrap_top     (wrap_top),
        .wrap_bot     (wrap_bot),
        .shift_dir    (shift_dir),
        .tx_data      (tx_fifo_rdata),
        .tx_empty     (tx_fifo_empty),
        .tx_pop       (core_tx_pop),
        .rx_data      (core_rx_data),
        .rx_full      (rx_fifo_full),
        .rx_push      (core_rx_push),
        .crc_in       (crc_out[7:0]),
        .stuff_stall (out_stuff_active),
        .destuff_drop (destuff_drop),
        .tx_shift_en  (tx_shift_en),
        .tx_shift_bit (tx_shift_bit),
        .rx_shift_en  (rx_shift_en),
        .rx_shift_bit (rx_shift_bit),
        .ext_valid    (ext_valid),
        .ext_subop    (ext_subop),
        .ext_arg      (ext_arg),
        .pio_in       (uio_in),
        .pio_out      (pio_out),
        .pio_oe       (pio_oe),
        .irq_pulse    (irq_pulse)
    );

    // 6. Option A Differentiator: Hardware CRC + Bit-Stuffer
    crc_engine u_crc (
        .clk          (clk),
        .rst_n        (rst_n),
        .ext_valid    (ext_valid),
        .ext_subop    (ext_subop),
        .ext_arg      (ext_arg),
        .tx_shift_en  (tx_shift_en),
        .tx_shift_bit (tx_shift_bit),
        .rx_shift_en  (rx_shift_en),
        .rx_shift_bit (rx_shift_bit),
        .crc_out      (crc_out),
        .crc_ok       (crc_ok)
    );

    bit_stuffer u_stuffer (
        .clk          (clk),
        .rst_n        (rst_n),
        .ext_valid    (ext_valid),
        .ext_subop    (ext_subop),
        .ext_arg      (ext_arg),
        .tx_shift_en  (tx_shift_en),
        .tx_stuff_ack (core_run && tick && out_stuff_active),        .tx_bit       (tx_shift_bit),
        .stuff_stall  (stuff_stall),
        .stuff_bit    (stuff_bit),
        .rx_sample_en (rx_shift_en),
        .rx_bit       (rx_shift_bit),
        .destuff_drop (destuff_drop),
        .stuff_err    (stuff_err)
    );

    // 7. Output Pin Muxing (matches info.yaml 24-pin map)
    reg [7:0] uio_out_mux;
    always @(*) begin
        uio_out_mux = pio_out;
        if (out_stuff_active) 
        uio_out_mux[out_base] = stuff_bit;
    end

    assign uio_out = uio_out_mux;
    assign uio_oe  = pio_oe;
    assign uo_out  = {tick, core_run, stuff_err, crc_ok, irq_pulse, !rx_fifo_empty, tx_fifo_full, cmd_miso};

    wire _unused = &{ena, pc, 1'b0};
endmodule