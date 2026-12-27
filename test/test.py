import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, ReadOnly, RisingEdge


def enc(op, delay, arg_hi, arg_lo):
    return (op << 13) | (delay << 8) | (arg_hi << 5) | arg_lo


# 7-instruction UART TX program (8 ticks/bit, LSB-first, wrap_bot=0, wrap_top=6)
UART_TX_PROG = [
    enc(0b110, 0, 0b000, 1),  # 0: SET PINS, 1       (idle HIGH)
    enc(0b100, 0, 0b001, 0),  # 1: PULL block
    enc(0b110, 0, 0b010, 7),  # 2: SET X, 7
    enc(0b110, 7, 0b000, 0),  # 3: SET PINS, 0 [7]   (Start bit = 8 ticks)
    enc(0b011, 6, 0b000, 1),  # 4: OUT PINS, 1 [6]   (Data bit = 7 ticks)
    enc(0b000, 0, 0b010, 4),  # 5: JMP X--, 4        (+1 tick = 8 ticks/bit)
    enc(0b110, 7, 0b000, 1),  # 6: SET PINS, 1 [7]   (Stop bit = 8 ticks, wrap->0)
]


async def spi_send_32(dut, cmd, addr, data, mode_load=1, core_en=0, slot=0):
    """Bit-bang one 32-bit SPI Mode 0 command frame into ui_in[1..3]."""
    word = ((cmd & 0xFF) << 24) | ((addr & 0xFF) << 16) | (data & 0xFFFF)
    base_ui = (slot << 5) | (core_en << 4) | mode_load

    # Pull CS_N low (bit 3 = 0)
    dut.ui_in.value = base_ui
    await ClockCycles(dut.clk, 4)

    for bit_idx in range(31, -1, -1):
        mosi = (word >> bit_idx) & 1
        # SCLK = 0, drive MOSI
        dut.ui_in.value = base_ui | (mosi << 2)
        await ClockCycles(dut.clk, 4)
        # SCLK = 1 (rising edge)
        dut.ui_in.value = base_ui | (mosi << 2) | (1 << 1)
        await ClockCycles(dut.clk, 4)

    # Pull CS_N high (bit 3 = 1)
    dut.ui_in.value = base_ui | (1 << 3)
    await ClockCycles(dut.clk, 4)


def decode_uart_frames(trace, ticks_per_bit=8):
    decoded = []
    i = 1
    while i < len(trace) - 10 * ticks_per_bit:
        if trace[i - 1] == 1 and trace[i] == 0:
            assert trace[i : i + ticks_per_bit] == [0] * ticks_per_bit
            byte_val = 0
            for b in range(8):
                s = i + (1 + b) * ticks_per_bit
                samples = trace[s : s + ticks_per_bit]
                assert len(set(samples)) == 1, f"Unstable bit {b}: {samples}"
                byte_val |= samples[0] << b
            stop_s = i + 9 * ticks_per_bit
            assert trace[stop_s : stop_s + ticks_per_bit] == [1] * ticks_per_bit
            decoded.append(byte_val)
            i = stop_s + ticks_per_bit
        else:
            i += 1
    return decoded


@cocotb.test()
async def test_project(dut):
    """Full-chip test: load UART TX over Host SPI -> run -> decode 0x55 & 0xA3 on PIO0."""
    cocotb.start_soon(Clock(dut.clk, 16, unit="ns").start())  # ~62.5 MHz

    # 1. Reset chip in LOAD mode (MODE_LOAD=1, CS_N=1, CORE_EN=0)
    dut.ena.value = 1
    dut.uio_in.value = 0
    dut.ui_in.value = (1 << 3) | 1  # CS_N=1, MODE_LOAD=1
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 4)

    # 2. Load 7-instruction UART TX program into slot 0 via Host SPI
    for addr, instr in enumerate(UART_TX_PROG):
        await spi_send_32(dut, 0x01, addr, instr)

    # 3. Configure divider (div_int=2, div_frac=0) and wrap (wrap_bot=0, wrap_top=6)
    await spi_send_32(dut, 0x02, 0x00, 2)             # div_int = 2
    await spi_send_32(dut, 0x02, 0x01, 0)             # div_frac = 0
    await spi_send_32(dut, 0x02, 0x02, 0)             # LSB-first, base pins = 0
    await spi_send_32(dut, 0x02, 0x03, (6 << 5) | 0)  # wrap_top=6, wrap_bot=0

    # 4. Push 0x55 and 0xA3 into TX FIFO over Host SPI
    expected = [0x55, 0xA3]
    for b in expected:
        await spi_send_32(dut, 0x03, 0x00, b)

    # 5. Switch to RUN mode (MODE_LOAD=0, CORE_EN=1, CS_N=1)
    dut.ui_in.value = (1 << 4) | (1 << 3)
    await ClockCycles(dut.clk, 2)
    assert ((int(dut.uo_out.value) >> 6) & 1) == 1, "Expected RUNNING (uo[6]) == 1"

    # 6. Capture PIO0 on every DBG_TICK pulse (uo[7])
    trace = []
    for _ in range(500):
        await RisingEdge(dut.clk)
        tick_was_high = (int(dut.uo_out.value) >> 7) & 1
        await ReadOnly()
        if tick_was_high:
            trace.append(int(dut.uio_out.value) & 1)

    received = decode_uart_frames(trace, ticks_per_bit=8)
    dut._log.info(f"Full-chip SPI-loaded UART TX decoded: {[hex(b) for b in received]}")
    assert received == expected, f"Expected {expected}, got {received}"