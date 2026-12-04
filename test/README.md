# UART-Controlled PWM Generator (TTGF26c, GF180MCU)

IEEE RF IC Design Series tape-out submission by Md. Al Khalid.

A small digital peripheral: an 8N1 UART command interface that sets, reads back
and outputs an 8-bit PWM duty cycle.

- Top module: `tt_um_alkhalid_uart_pwm` (1x1 tile, 10 MHz)
- Commands: `D`+duty (set), `R` (read), `P` (ping -> `K`), `C` (clear error), other -> `?`
- Pins: RX = ui[0], baud select = ui[2:1], TX = uo[0], PWM = uo[1], frame error = uo[2]
- Full datasheet, pin map and hardware test plan: [docs/info.md](docs/info.md)
- Tests: `cd test && make` (cocotb + Icarus Verilog)

Licensed under Apache-2.0.