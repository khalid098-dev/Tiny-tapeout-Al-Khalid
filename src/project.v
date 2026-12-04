/*
 * Copyright (c) 2026 Md. Al Khalid
 * SPDX-License-Identifier: Apache-2.0
 *
 * UART-controlled PWM generator (8N1).
 * Commands (one byte each, 8N1):
 *   'D' (0x44) + <duty>  set PWM duty (0..255); duty/256 of each period is high
 *   'R' (0x52)           reply with the current duty byte
 *   'P' (0x50)           ping, reply 'K' (0x4B)
 *   'C' (0x43)           clear the sticky framing-error flag
 *   anything else        reply '?' (0x3F)
 */

`default_nettype none

// ---------------------------------------------------------------- UART RX
module tt_uart_rx (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [8:0] div,     // clock cycles per bit
    input  wire       rx,
    output reg  [7:0] data,
    output reg        valid,   // 1-cycle pulse: good frame received
    output reg        ferr,    // 1-cycle pulse: stop bit was not high
    output wire       busy
);
  localparam [2:0] S_IDLE = 3'd0, S_START = 3'd1, S_DATA = 3'd2,
                   S_STOP = 3'd3, S_WAITH = 3'd4;

  reg [2:0] state;
  reg [8:0] cnt;
  reg [2:0] idx;
  reg [7:0] sh;
  reg       rx_m, rx_s;

  assign busy = (state != S_IDLE);

  always @(posedge clk) begin
    if (!rst_n) begin
      state <= S_IDLE;
      cnt   <= 9'd0;
      idx   <= 3'd0;
      sh    <= 8'd0;
      data  <= 8'd0;
      valid <= 1'b0;
      ferr  <= 1'b0;
      rx_m  <= 1'b1;
      rx_s  <= 1'b1;
    end else begin
      rx_m  <= rx;
      rx_s  <= rx_m;
      valid <= 1'b0;
      ferr  <= 1'b0;
      case (state)
        S_IDLE: begin
          if (!rx_s) begin
            cnt   <= {1'b0, div[8:1]} - 9'd1;  // half a bit
            state <= S_START;
          end
        end
        S_START: begin
          if (cnt == 9'd0) begin
            if (!rx_s) begin                   // start bit confirmed
              cnt   <= div - 9'd1;
              idx   <= 3'd0;
              state <= S_DATA;
            end else begin
              state <= S_IDLE;                 // glitch, ignore
            end
          end else cnt <= cnt - 9'd1;
        end
        S_DATA: begin
          if (cnt == 9'd0) begin
            sh  <= {rx_s, sh[7:1]};            // LSB first
            cnt <= div - 9'd1;
            if (idx == 3'd7) state <= S_STOP;
            else idx <= idx + 3'd1;
          end else cnt <= cnt - 9'd1;
        end
        S_STOP: begin
          if (cnt == 9'd0) begin
            if (rx_s) begin
              data  <= sh;
              valid <= 1'b1;
              state <= S_IDLE;
            end else begin
              ferr  <= 1'b1;
              state <= S_WAITH;                // wait for line to return high
            end
          end else cnt <= cnt - 9'd1;
        end
        S_WAITH: begin
          if (rx_s) state <= S_IDLE;
        end
        default: state <= S_IDLE;
      endcase
    end
  end
endmodule

// ---------------------------------------------------------------- UART TX
module tt_uart_tx (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [8:0] div,
    input  wire       start,   // honoured only when !busy
    input  wire [7:0] data,
    output reg        tx,
    output reg        busy
);
  reg [9:0] sh;
  reg [8:0] cnt;
  reg [3:0] bitcnt;

  always @(posedge clk) begin
    if (!rst_n) begin
      tx     <= 1'b1;
      busy   <= 1'b0;
      sh     <= 10'h3FF;
      cnt    <= 9'd0;
      bitcnt <= 4'd0;
    end else if (!busy) begin
      if (start) begin
        sh     <= {1'b1, data, 1'b0};
        tx     <= 1'b0;                        // start bit
        busy   <= 1'b1;
        cnt    <= div - 9'd1;
        bitcnt <= 4'd0;
      end
    end else begin
      if (cnt == 9'd0) begin
        cnt <= div - 9'd1;
        if (bitcnt == 4'd9) begin
          busy <= 1'b0;                        // stop bit finished
        end else begin
          sh     <= {1'b1, sh[9:1]};
          tx     <= sh[1];
          bitcnt <= bitcnt + 4'd1;
        end
      end else cnt <= cnt - 9'd1;
    end
  end
endmodule

// -------------------------------------------------------------------- PWM
module tt_pwm (
    input  wire       clk,
    input  wire       rst_n,
    input  wire [7:0] duty,
    output reg        out
);
  reg [7:0] cnt;
  always @(posedge clk) begin
    if (!rst_n) begin
      cnt <= 8'd0;
      out <= 1'b0;
    end else begin
      cnt <= cnt + 8'd1;
      out <= (cnt < duty);
    end
  end
endmodule

// -------------------------------------------------------------------- TOP
module tt_um_alkhalid_uart_pwm (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);
  // ui_in[0]   : UART RX
  // ui_in[2:1] : baud select, 115200 baud for 00:10MHz 01:20MHz 10:25MHz 11:50MHz
  wire       rx_pin  = ui_in[0];
  wire [1:0] baudsel = ui_in[2:1];

  reg [8:0] div;
  always @(*) begin
    case (baudsel)
      2'b00:   div = 9'd87;    // 10 MHz / 115200
      2'b01:   div = 9'd174;   // 20 MHz / 115200
      2'b10:   div = 9'd217;   // 25 MHz / 115200
      default: div = 9'd434;   // 50 MHz / 115200
    endcase
  end

  wire [7:0] rx_data;
  wire       rx_valid, rx_ferr, rx_busy;
  tt_uart_rx u_rx (.clk(clk), .rst_n(rst_n), .div(div), .rx(rx_pin),
                   .data(rx_data), .valid(rx_valid), .ferr(rx_ferr), .busy(rx_busy));

  reg        pend;
  reg  [7:0] pend_data;
  wire       tx_busy, tx_pin;
  wire       tx_start = pend & ~tx_busy;
  tt_uart_tx u_tx (.clk(clk), .rst_n(rst_n), .div(div), .start(tx_start),
                   .data(pend_data), .tx(tx_pin), .busy(tx_busy));

  reg [7:0] duty;
  reg       wait_duty;      // previous byte was 'D'
  reg       ferr_flag;      // sticky framing error

  wire pwm_out;
  tt_pwm u_pwm (.clk(clk), .rst_n(rst_n), .duty(duty), .out(pwm_out));

  always @(posedge clk) begin
    if (!rst_n) begin
      pend      <= 1'b0;
      pend_data <= 8'd0;
      duty      <= 8'd0;
      wait_duty <= 1'b0;
      ferr_flag <= 1'b0;
    end else begin
      if (tx_start) pend <= 1'b0;
      if (rx_ferr)  ferr_flag <= 1'b1;
      if (rx_valid) begin
        if (wait_duty) begin
          duty      <= rx_data;
          wait_duty <= 1'b0;
        end else begin
          case (rx_data)
            8'h44: wait_duty <= 1'b1;                       // 'D'
            8'h52: begin pend <= 1'b1; pend_data <= duty; end  // 'R'
            8'h50: begin pend <= 1'b1; pend_data <= 8'h4B; end // 'P' -> 'K'
            8'h43: ferr_flag <= 1'b0;                       // 'C'
            default: begin pend <= 1'b1; pend_data <= 8'h3F; end // '?'
          endcase
        end
      end
    end
  end

  assign uo_out  = {3'b000, tx_busy, rx_busy, ferr_flag, pwm_out, tx_pin};
  assign uio_out = 8'd0;
  assign uio_oe  = 8'd0;

  wire _unused = &{ena, uio_in, ui_in[7:3], 1'b0};
endmodule