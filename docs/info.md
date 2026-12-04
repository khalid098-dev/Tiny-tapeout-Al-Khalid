<!---
This file is used to generate your project datasheet.
-->

## How it works

A small UART-controlled PWM peripheral. A host sends single-byte commands
over a standard 8N1 serial link (LSB first, idle high). The design has four
blocks: a UART receiver (2-flop input synchroniser, start-bit confirmation at
mid-bit, sampling at mid-bit, stop-bit check), a UART transmitter, a command
decoder and an 8-bit PWM generator.

| Byte sent | Meaning | Reply |
|---|---|---|
| `D` (0x44) then `<duty>` | Set PWM duty. The byte after `D` is always data, even if it looks like a command. | none |
| `R` (0x52) | Read back the current duty | duty byte |
| `P` (0x50) | Ping | `K` (0x4B) |
| `C` (0x43) | Clear the sticky framing-error flag | none |
| any other byte | Unknown command | `?` (0x3F) |

PWM: an 8-bit counter runs freely, so the output is high for `duty` clocks out
of every 256. Duty 0 = always low; duty 255 = high 255/256 of the time.
PWM frequency = clock / 256 (about 39 kHz at 10 MHz). Duty is 0 after reset.

A frame with a low stop bit is discarded (not executed), sets the sticky
FRAME_ERR flag and the receiver waits for the line to return high.
A start bit shorter than half a bit time is ignored as a glitch.

Baud rate is 115200 for the clock selected by BAUD_SEL:

| ui[2:1] | Clock | Clocks per bit |
|---|---|---|
| 00 | 10 MHz | 87 |
| 01 | 20 MHz | 174 |
| 10 | 25 MHz | 217 |
| 11 | 50 MHz | 434 |

## Pin map

| Pin | Dir | Function |
|---|---|---|
| ui[0] | in | UART RX (keep high when idle) |
| ui[1], ui[2] | in | Baud select (see table) |
| uo[0] | out | UART TX (idle high) |
| uo[1] | out | PWM output |
| uo[2] | out | Sticky framing-error flag |
| uo[3] | out | Receiver busy |
| uo[4] | out | Transmitter busy |
| uio[7:0] | in | Unused (never driven) |

## How to test

Setup: 3.3 V board supply, clock 10 MHz, ui[2:1] = 00, a USB-serial adapter
or the on-board microcontroller connected to ui[0] (RX) and uo[0] (TX),
8 data bits, no parity, 1 stop bit, 115200 baud. Oscilloscope or logic
analyser on uo[1].

1. Hold `rst_n` low for at least 10 clocks, then release. Check uo[0] is high,
   uo[1] is low, uo[2] is low.
2. Send `P`. Expect `K` back.
3. Send `D` then 0x80. Send `R`. Expect 0x80 back. Check uo[1] is high 50 % of
   the time at about 39 kHz.
4. Send `D` then 0x40: duty about 25 %. Send `D` then 0x00: output stays low.
5. Send an unknown byte such as `x`. Expect `?` back.
6. Optional error test: send a frame with the stop bit held low. Expect
   uo[2] to go high and no command to run. Send `C` and uo[2] returns low.

Pass: all replies match, and measured duty is within 1 % of duty/256.

## External hardware

None. Only a UART source/sink and an oscilloscope or logic analyser.