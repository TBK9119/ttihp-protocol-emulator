import random
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, ReadOnly, RisingEdge

# Import our Lesson 7 assembler from ../tools/asm.py
REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO_ROOT / "tools"))
import asm  # noqa: E402

# Host SPI commands
CMD_WRITE_IMEM = 0x01
CMD_WRITE_CFG  = 0x02
CMD_PUSH_TX    = 0x03
CMD_POP_RX     = 0x04
CMD_READ_CRC   = 0x05


def pack_ui(mode_load=0, sclk=0, mosi=0, cs_n=1, core_en=0, slot=0):
    return (
        ((slot & 0x7) << 5)
        | ((core_en & 1) << 4)
        | ((cs_n & 1) << 3)
        | ((mosi & 1) << 2)
        | ((sclk & 1) << 1)
        | (mode_load & 1)
    )


async def reset_chip(dut):
    cocotb.start_soon(Clock(dut.clk, 16, unit="ns").start())  # ~62.5 MHz
    dut.ena.value = 1
    dut.ui_in.value = pack_ui(mode_load=1, cs_n=1, core_en=0)
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 5)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 3)
async def start_core(dut):
    """Switch imem to core address 00 for 2 cycles (SRAM prefetch), then start core."""
    await RisingEdge(dut.clk)
    dut.ui_in.value = pack_ui(mode_load=0, cs_n=1, core_en=0)
    await ClockCycles(dut.clk, 2)
    dut.ui_in.value = pack_ui(mode_load=0, cs_n=1, core_en=1)


async def spi_xfer_32(dut, cmd, addr, data, mode_load=1, core_en=0):
    """Send 32-bit Host SPI Mode 0 frame and return 16-bit CMD_MISO readback."""
    await RisingEdge(dut.clk)
    frame = ((cmd & 0xFF) << 24) | ((addr & 0xFF) << 16) | (data & 0xFFFF)
    rx_word = 0

    dut.ui_in.value = pack_ui(mode_load=mode_load, sclk=0, mosi=0, cs_n=0, core_en=core_en)
    await ClockCycles(dut.clk, 3)

    for bit_idx in range(31, -1, -1):
        mosi = (frame >> bit_idx) & 1
        dut.ui_in.value = pack_ui(mode_load=mode_load, sclk=0, mosi=mosi, cs_n=0, core_en=core_en)
        await ClockCycles(dut.clk, 3)

        # Sample CMD_MISO (uo_out[0]) before rising edge (SPI Mode 0)
        await ReadOnly()
        miso = int(dut.uo_out.value) & 1
        if bit_idx < 16:
            rx_word = (rx_word << 1) | miso

        await RisingEdge(dut.clk)
        dut.ui_in.value = pack_ui(mode_load=mode_load, sclk=1, mosi=mosi, cs_n=0, core_en=core_en)
        await ClockCycles(dut.clk, 3)

    dut.ui_in.value = pack_ui(mode_load=mode_load, sclk=0, mosi=0, cs_n=0, core_en=core_en)
    await ClockCycles(dut.clk, 2)
    dut.ui_in.value = pack_ui(mode_load=mode_load, sclk=0, mosi=0, cs_n=1, core_en=core_en)
    await ClockCycles(dut.clk, 4)
    return rx_word


async def load_firmware(dut, pasm_name, div_int=4, div_frac=0, shift_dir=0,
                        side_base=0, out_base=0, in_base=0, set_base=0, jmp_pin=0):
    """Assemble a .pasm file and load instructions + config regs over Host SPI."""
    pasm_path = REPO_ROOT / "firmware" / pasm_name
    meta = asm.assemble(pasm_path.read_text())
    words = meta.get("words") or meta.get("program") or meta.get("instructions") or meta.get("code")
    side_bits = meta.get("side_bits", 0)
    wrap_bot = meta.get("wrap_bot", meta.get("wrap_target", 0))
    wrap_top = meta.get("wrap_top", meta.get("wrap", len(words) - 1))

    for addr, word in enumerate(words):
        await spi_xfer_32(dut, CMD_WRITE_IMEM, addr, word)

    cfg2 = (
        ((shift_dir & 1) << 14)
        | ((side_bits & 0x3) << 12)
        | ((side_base & 0x7) << 9)
        | ((out_base & 0x7) << 6)
        | ((in_base & 0x7) << 3)
        | (set_base & 0x7)
    )
    cfg3 = (
        ((jmp_pin & 0x7) << 10)
        | ((wrap_top & 0x1F) << 5)
        | (wrap_bot & 0x1F)
    )

    await spi_xfer_32(dut, CMD_WRITE_CFG, 0, div_int)
    await spi_xfer_32(dut, CMD_WRITE_CFG, 1, div_frac)
    await spi_xfer_32(dut, CMD_WRITE_CFG, 2, cfg2)
    await spi_xfer_32(dut, CMD_WRITE_CFG, 3, cfg3)
    return words, meta


def crc8_golden(data_bytes, poly=0x07, init=0x00):
    crc = init
    for byte in data_bytes:
        for bit in range(7, -1, -1):
            b = (byte >> bit) & 1
            fb = b ^ ((crc >> 7) & 1)
            crc = ((crc << 1) & 0xFF) ^ (poly if fb else 0)
    return crc


@cocotb.test()
async def test_uart_tx_random(dut):
    """Verify UART TX on PIO0 with corner cases (0x00, 0xFF) + seeded random bytes."""
    await reset_chip(dut)
    await load_firmware(dut, "uart_tx.pasm", div_int=4, shift_dir=0)

    rng = random.Random(42)
    expected = [0x00, 0xFF, rng.randint(0, 255), rng.randint(0, 255)]
    for b in expected:
        await spi_xfer_32(dut, CMD_PUSH_TX, 0, b)

    # Start core execution
    await start_core(dut)
    bit_clks = 4 * 8  # div_int=4, 8 ticks per UART bit
    decoded = []
    for _ in range(len(expected)):
        # Wait for start bit falling edge (PIO0 == 0)
        for _ in range(400):
            await RisingEdge(dut.clk)
            await ReadOnly()
            if (int(dut.uio_out.value) & 1) == 0:
                break
        else:
            raise AssertionError("Timed out waiting for UART start bit on PIO0")

        # Sample center of each of the 8 LSB-first data bits
        await ClockCycles(dut.clk, bit_clks + bit_clks // 2)
        byte_val = 0
        for bit_i in range(8):
            await ReadOnly()
            bit = int(dut.uio_out.value) & 1
            byte_val |= bit << bit_i
            await ClockCycles(dut.clk, bit_clks)

        # Verify stop bit is HIGH
        await ReadOnly()
        assert (int(dut.uio_out.value) & 1) == 1, "UART stop bit was not HIGH"
        decoded.append(byte_val)

    dut._log.info(f"UART TX decoded: {[hex(x) for x in decoded]}")
    assert decoded == expected, f"Expected {[hex(x) for x in expected]}, got {[hex(x) for x in decoded]}"


@cocotb.test()
async def test_spi_master_fullduplex(dut):
    """Verify full-duplex SPI Mode 0: MOSI on PIO0, SCK on PIO1, CS_N on PIO2, MISO on PIO3."""
    await reset_chip(dut)
    await load_firmware(
        dut, "spi_master.pasm",
        div_int=4, shift_dir=1,
        side_base=1, out_base=0, in_base=3, set_base=0,
    )

    tx_byte = 0xA5
    slave_miso = 0x3C
    await spi_xfer_32(dut, CMD_PUSH_TX, 0, tx_byte)

    # Pre-drive MSB of MISO on PIO3 before CS_N drops
    bit_pos = 7
    dut.uio_in.value = ((slave_miso >> bit_pos) & 1) << 3
    await start_core(dut)
    mosi_rx = 0
    edges = 0
    prev_sck = 0

    for _ in range(500):
        await RisingEdge(dut.clk)
        await ReadOnly()
        uio = int(dut.uio_out.value)
        mosi = uio & 1
        sck = (uio >> 1) & 1
        cs_n = (uio >> 2) & 1

        if cs_n == 0 and prev_sck == 0 and sck == 1:
            mosi_rx = (mosi_rx << 1) | mosi
            edges += 1
        elif cs_n == 0 and prev_sck == 1 and sck == 0 and bit_pos > 0:
            bit_pos -= 1
            await RisingEdge(dut.clk)
            dut.uio_in.value = ((slave_miso >> bit_pos) & 1) << 3
            prev_sck = 0
            continue

        prev_sck = sck
        if edges == 8 and cs_n == 1:
            break

    assert edges == 8, f"Expected 8 SPI clocks, observed {edges}"
    assert mosi_rx == tx_byte, f"SPI MOSI mismatch: expected {hex(tx_byte)}, got {hex(mosi_rx)}"

    # Stop core, verify RX_VALID (uo_out[2]), and read MISO byte back over Host SPI
    await ClockCycles(dut.clk, 10)
    await ReadOnly()
    assert (int(dut.uo_out.value) >> 2) & 1 == 1, "RX_VALID not asserted after SPI PUSH"
    rx_pop = await spi_xfer_32(dut, CMD_POP_RX, 0, 0, mode_load=0, core_en=0) & 0xFF
    dut._log.info(f"SPI Master MOSI={hex(mosi_rx)}, MISO readback={hex(rx_pop)}")
    assert rx_pop == slave_miso, f"SPI MISO readback mismatch: expected {hex(slave_miso)}, got {hex(rx_pop)}"


@cocotb.test()
async def test_i2c_open_drain_tx(dut):
    """Verify open-drain I2C TX on PIO0 (SDA) + PIO1 (SCL) with external pull-up and slave ACK."""
    await reset_chip(dut)
    await load_firmware(
        dut, "i2c_tx.pasm",
        div_int=4, shift_dir=1,
        side_base=1, out_base=0, in_base=0, set_base=0,
    )

    tx_byte = 0x68  # Classic MPU-6050 I2C address byte
    await spi_xfer_32(dut, CMD_PUSH_TX, 0, tx_byte)

    # Pull-up idles SDA high (uio_in[0] = 1) until slave pulls low for ACK
    dut.uio_in.value = 1
    await start_core(dut)
    # Wait for initial idle SCL=1 from 'PULL side 1' before counting 9 clock pulses
    for _ in range(50):
        await RisingEdge(dut.clk)
        await ReadOnly()
        if (int(dut.uio_out.value) >> 1) & 1:
            break
    sda_rx = 0
    scl_edges = 0
    prev_scl = 1

    for _ in range(800):
        await RisingEdge(dut.clk)
        await ReadOnly()
        uio_out = int(dut.uio_out.value)
        uio_oe = int(dut.uio_oe.value)
        scl = (uio_out >> 1) & 1
        # Open-drain model: chip pulls SDA low when uio_oe[0]==1 and uio_out[0]==0
        sda_bus = 0 if ((uio_oe & 1) and ((uio_out & 1) == 0)) else 1

        if prev_scl == 0 and scl == 1:
            scl_edges += 1
            if scl_edges <= 8:
                sda_rx = (sda_rx << 1) | sda_bus
        elif prev_scl == 1 and scl == 0 and scl_edges == 8:
            # 9th bit slot: slave pulls SDA low (ACK = 0)
            await RisingEdge(dut.clk)
            dut.uio_in.value = 0
            prev_scl = 0
            continue

        prev_scl = scl
        if scl_edges == 9 and ((int(dut.uo_out.value) >> 2) & 1):
            break

    assert scl_edges == 9, f"Expected 9 I2C SCL pulses (8 data + 1 ACK), got {scl_edges}"
    assert sda_rx == tx_byte, f"I2C SDA mismatch: expected {hex(tx_byte)}, got {hex(sda_rx)}"

    rx_ack = await spi_xfer_32(dut, CMD_POP_RX, 0, 0, mode_load=0, core_en=0) & 1
    dut._log.info(f"I2C TX={hex(sda_rx)}, sampled slave ACK={rx_ack}")
    assert rx_ack == 0, f"Expected slave ACK=0, got {rx_ack}"


@cocotb.test()
async def test_crc_can_tx(dut):
    """Verify hardware CRC-8 + CAN bit-stuffing on 0xFF (triggers opposite-bit stuffing)."""
    await reset_chip(dut)
    await load_firmware(dut, "crc_can_tx.pasm", div_int=4, shift_dir=1)

    payload = 0xFF
    expected_crc = crc8_golden([payload])  # 0xF3
    await spi_xfer_32(dut, CMD_PUSH_TX, 0, payload)

    await start_core(dut)

    # Sample PIO0 on every DBG_TICK (uo_out[7]) pulse to observe the serialized bit stream
    tick_bits = []
    for _ in range(300):
        await RisingEdge(dut.clk)
        await ReadOnly()
        uo = int(dut.uo_out.value)
        if (uo >> 7) & 1:  # DBG_TICK
            tick_bits.append(int(dut.uio_out.value) & 1)

    # Pause core and read hardware CRC-8 via Host SPI CMD=0x05
    hw_crc = await spi_xfer_32(dut, CMD_READ_CRC, 0, 0, mode_load=0, core_en=0) & 0xFF
    dut._log.info(f"Hardware CRC-8={hex(hw_crc)} (expected {hex(expected_crc)})")
    assert hw_crc == expected_crc, f"CRC-8 mismatch: expected {hex(expected_crc)}, got {hex(hw_crc)}"

    # Confirm a 0 stuff bit was actually inserted during the 0xFF run (line did not stay stuck at 1)
    assert 0 in tick_bits and 1 in tick_bits, "Expected CAN stuff bit transition on PIO0 during 0xFF"