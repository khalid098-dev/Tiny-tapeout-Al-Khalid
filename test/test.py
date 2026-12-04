# SPDX-FileCopyrightText: 2026 Md. Al Khalid
# SPDX-License-Identifier: Apache-2.0
#
# cocotb tests for tt_um_alkhalid_uart_pwm (UART-controlled PWM, 8N1).
# Clock: 10 MHz, baud select 00 -> 87 clocks per bit (~115200 baud).

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

BIT = 87          # clocks per bit for baud select 00
TX, PWM, FERR, RXB, TXB = 0, 1, 2, 3, 4   # uo_out bit positions


def resolved_int(signal, name="signal"):
    """Convert a cocotb logic vector to int, failing clearly if X/Z is present."""
    val = signal.value
    if not val.is_resolvable:
        raise AssertionError(f"{name} has unresolvable bits (X/Z): {val.binstr}")
    return int(val)


def uo(dut, bit):
    return (resolved_int(dut.uo_out, "uo_out") >> bit) & 1


async def reset(dut, baudsel=0, start_clock=True):
    dut._log.info(f"reset (baudsel={baudsel})")
    if start_clock:
        cocotb.start_soon(Clock(dut.clk, 100, "ns").start())
    dut.ena.value = 1
    dut.ui_in.value = 0x01 | (baudsel << 1)   # RX idle high
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 5)


def set_rx(dut, level, baudsel=0):
    dut.ui_in.value = (level & 1) | (baudsel << 1)


async def send_byte(dut, byte, bit=BIT, baudsel=0, stop=1):
    """Bit-bang one 8N1 frame on ui_in[0]."""
    set_rx(dut, 0, baudsel)
    await ClockCycles(dut.clk, bit)
    for i in range(8):
        set_rx(dut, (byte >> i) & 1, baudsel)
        await ClockCycles(dut.clk, bit)
    set_rx(dut, stop, baudsel)
    await ClockCycles(dut.clk, bit)
    set_rx(dut, 1, baudsel)
    await ClockCycles(dut.clk, bit)        # idle gap


async def recv_byte(dut, bit=BIT, timeout_bits=60):
    """Wait for a start bit on uo_out[0] and decode one frame."""
    for _ in range(timeout_bits * bit):
        await RisingEdge(dut.clk)
        if uo(dut, TX) == 0:
            break
    else:
        raise AssertionError("timeout waiting for TX start bit")
    await ClockCycles(dut.clk, bit // 2)
    assert uo(dut, TX) == 0, "start bit not low at mid-bit"
    val = 0
    for i in range(8):
        await ClockCycles(dut.clk, bit)
        val |= uo(dut, TX) << i
    await ClockCycles(dut.clk, bit)
    assert uo(dut, TX) == 1, "stop bit not high"
    return val


@cocotb.test()
async def test_reset_state(dut):
    await reset(dut)
    assert uo(dut, TX) == 1, "TX must idle high"
    assert uo(dut, PWM) == 0, "PWM must be low after reset"
    assert uo(dut, FERR) == 0
    assert uo(dut, RXB) == 0 and uo(dut, TXB) == 0
    assert resolved_int(dut.uio_oe, "uio_oe") == 0
    assert resolved_int(dut.uio_out, "uio_out") == 0


@cocotb.test()
async def test_ping(dut):
    await reset(dut)
    cocotb.start_soon(send_byte(dut, ord("P")))
    assert await recv_byte(dut) == ord("K")


@cocotb.test()
async def test_set_and_read_duty(dut):
    await reset(dut)
    for duty in (0x80, 0x01, 0xFF, 0x00, 0x37):
        await send_byte(dut, ord("D"))
        await send_byte(dut, duty)
        cocotb.start_soon(send_byte(dut, ord("R")))
        assert await recv_byte(dut) == duty, f"readback of {duty:#x}"


@cocotb.test()
async def test_pwm_duty_cycle(dut):
    await reset(dut)
    for duty in (0, 64, 128, 200, 255):
        await send_byte(dut, ord("D"))
        await send_byte(dut, duty)
        await ClockCycles(dut.clk, 600)          # let it settle
        high = 0
        for _ in range(256 * 4):                 # 4 full PWM periods
            await RisingEdge(dut.clk)
            high += uo(dut, PWM)
        assert high == duty * 4, f"duty {duty}: high={high}, expected {duty * 4}"


@cocotb.test()
async def test_data_byte_is_not_a_command(dut):
    """The byte after 'D' is data even if it equals a command character."""
    await reset(dut)
    await send_byte(dut, ord("D"))
    await send_byte(dut, ord("R"))               # 0x52 as duty value
    cocotb.start_soon(send_byte(dut, ord("R")))
    assert await recv_byte(dut) == ord("R")      # duty read back = 0x52
    # and no stray reply was generated for the data byte
    await ClockCycles(dut.clk, BIT * 15)
    assert uo(dut, TX) == 1


@cocotb.test()
async def test_unknown_command(dut):
    await reset(dut)
    for c in (0x00, ord("x"), 0xFF):
        cocotb.start_soon(send_byte(dut, c))
        assert await recv_byte(dut) == ord("?")
        await ClockCycles(dut.clk, BIT * 3)


@cocotb.test()
async def test_framing_error_and_clear(dut):
    await reset(dut)
    await send_byte(dut, ord("D"), stop=0)       # bad stop bit
    await ClockCycles(dut.clk, BIT * 2)
    assert uo(dut, FERR) == 1, "framing error flag must be set"
    # the bad frame must NOT have been executed as a command
    await ClockCycles(dut.clk, BIT * 5)
    assert uo(dut, TX) == 1
    await send_byte(dut, ord("C"))               # clear
    await ClockCycles(dut.clk, 5)
    assert uo(dut, FERR) == 0, "flag must clear on 'C'"
    cocotb.start_soon(send_byte(dut, ord("P")))
    assert await recv_byte(dut) == ord("K"), "still works after an error"


@cocotb.test()
async def test_glitch_on_rx_ignored(dut):
    await reset(dut)
    set_rx(dut, 0)
    await ClockCycles(dut.clk, 10)               # far shorter than half a bit
    set_rx(dut, 1)
    await ClockCycles(dut.clk, BIT * 15)
    assert uo(dut, TX) == 1 and uo(dut, FERR) == 0


@cocotb.test()
async def test_back_to_back_commands(dut):
    """Send two commands with no idle gap beyond the stop bit."""
    await reset(dut)

    async def burst():
        for byte in (ord("P"), ord("P")):
            set_rx(dut, 0); await ClockCycles(dut.clk, BIT)
            for i in range(8):
                set_rx(dut, (byte >> i) & 1); await ClockCycles(dut.clk, BIT)
            set_rx(dut, 1); await ClockCycles(dut.clk, BIT)

    cocotb.start_soon(burst())
    assert await recv_byte(dut) == ord("K")
    assert await recv_byte(dut) == ord("K")


@cocotb.test()
async def test_baud_select_11(dut):
    """Baud select 11 -> 434 clocks per bit."""
    await reset(dut, baudsel=3)
    cocotb.start_soon(send_byte(dut, ord("P"), bit=434, baudsel=3))
    assert await recv_byte(dut, bit=434) == ord("K")