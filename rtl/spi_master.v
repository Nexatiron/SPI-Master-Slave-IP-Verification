// =============================================================================
// spi_master.v -- Configurable full-duplex SPI Master (MSB-first)
//
// Features:
//   * All four SPI modes (CPOL/CPHA) selectable at run time (sampled on start)
//   * Programmable SCLK half-period via clk_div_i (SCLK period = 2*clk_div_i
//     system clock cycles)
//   * 2-FF synchronizer on MISO for safe board-level operation
//   * Automatic CS_n generation with configurable post-transfer CS hold time
//   * Supports back-to-back transfers (assert start when busy == 0)
//
// Timing convention (canonical SPI):
//   leading edge  = first  SCLK transition after CS asserts (to ~CPOL)
//   trailing edge = second SCLK transition of each bit (back to CPOL)
//   CPHA = 0 : sample on leading, shift on trailing
//   CPHA = 1 : shift on leading (first leading edge presents MSB), sample on
//              trailing
//   CPOL = 0 : SCLK idle low;  CPOL = 1 : SCLK idle high
//
// Recommended clk_div_i >= 8 when the slave is on another clock domain (two
// synchronization stages on both sides); minimum is 2 for a common-clock link.
// =============================================================================

`timescale 1ns/1ps

module spi_master #(
    parameter integer DATA_W      = 8,   // transfer width in bits (>= 2)
    parameter integer HOLD_CYCLES = 4    // sys clks CS_n stays low after last edge
)(
    input  wire                  clk,
    input  wire                  rst_n,

    input  wire                  start,      // pulse to begin a transfer
    input  wire [DATA_W-1:0]     tx_data,    // sampled at start
    output reg  [DATA_W-1:0]     rx_data,    // valid when done pulses
    output wire                  done,       // 1-cycle pulse at frame end
    output wire                  busy,       // 1 while a frame is in progress

    input  wire                  cpol_i,     // clock polarity (sampled at start)
    input  wire                  cpha_i,     // clock phase    (sampled at start)
    input  wire [7:0]            clk_div_i,  // sys clks per SCLK half-period

    input  wire                  miso_i,
    output wire                  mosi_o,
    output reg                   sclk_o,
    output reg                   cs_n_o
);

    localparam [1:0] ST_IDLE   = 2'd0,
                     ST_ACTIVE = 2'd1,
                     ST_HOLD   = 2'd2;

    reg [1:0]             state;
    reg [DATA_W-1:0]      tx_shift;
    reg [DATA_W-1:0]      rx_shift;
    integer               bit_cnt;
    reg [7:0]             div_cnt;
    reg [7:0]             div_val;
    integer               hold_cnt;
    reg                   cpol_reg;
    reg                   cpha_reg;
    reg                   first_edge;
    reg                   done_q;

    // MISO synchronizer
    reg                   miso_meta;
    reg                   miso_sync;

    // Hold the final MOSI bit through CS_HOLD so that a synchronized slave
    // sampling on the last trailing edge (CPHA=1) still sees valid data.
    assign mosi_o = (state != ST_IDLE) ? tx_shift[DATA_W-1] : 1'b0;
    assign done   = done_q;
    assign busy   = (state != ST_IDLE);

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            miso_meta <= 1'b0;
            miso_sync <= 1'b0;
        end else begin
            miso_meta <= miso_i;
            miso_sync <= miso_meta;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= ST_IDLE;
            sclk_o     <= 1'b0;
            cs_n_o     <= 1'b1;
            tx_shift   <= {DATA_W{1'b0}};
            rx_shift   <= {DATA_W{1'b0}};
            rx_data    <= {DATA_W{1'b0}};
            bit_cnt    <= 0;
            div_cnt    <= 8'd0;
            div_val    <= 8'd8;
            hold_cnt   <= 0;
            cpol_reg   <= 1'b0;
            cpha_reg   <= 1'b0;
            first_edge <= 1'b0;
            done_q     <= 1'b0;
        end else begin
            done_q <= 1'b0;

            case (state)
                ST_IDLE: begin
                    cs_n_o   <= 1'b1;
                    cpol_reg <= cpol_i;
                    sclk_o   <= cpol_i;     // SCLK idle polarity

                    if (start) begin
                        // Clamp divider to >= 8 for sync-safe operation.
                        div_val    <= (clk_div_i > 8'd8) ? clk_div_i : 8'd8;
                        cpha_reg   <= cpha_i;
                        tx_shift   <= tx_data;
                        rx_shift   <= {DATA_W{1'b0}};
                        rx_data    <= {DATA_W{1'b0}};
                        bit_cnt    <= 0;
                        first_edge <= 1'b1;
                        div_cnt    <= ((clk_div_i > 8'd8) ? clk_div_i : 8'd8) - 8'd1;
                        hold_cnt   <= HOLD_CYCLES - 1;
                        cs_n_o     <= 1'b0; // asserts CS (first edge is div_val cycles later)
                        state      <= ST_ACTIVE;
                    end
                end

                ST_ACTIVE: begin
                    if (div_cnt == 8'd0) begin
                        // ---- One SCLK edge occurs on this clock cycle ----
                        div_cnt <= div_val - 8'd1;
                        sclk_o  <= ~sclk_o;

                        // A leading edge moves SCLK away from CPOL; a trailing
                        // edge returns it to CPOL.
                        if ((~sclk_o) != cpol_reg) begin : leading_edge
                            if (!cpha_reg) begin
                                // CPHA=0: sample on leading edge
                                rx_shift <= {rx_shift[DATA_W-2:0], miso_sync};
                            end else begin
                                // CPHA=1: shift on leading edge; first leading
                                // edge only presents the MSB (no shift).
                                if (first_edge)
                                    first_edge <= 1'b0;
                                else
                                    tx_shift <= {tx_shift[DATA_W-2:0], 1'b0};
                            end
                        end else begin : trailing_edge
                            if (cpha_reg) begin
                                // CPHA=1: sample on trailing edge
                                rx_shift <= {rx_shift[DATA_W-2:0], miso_sync};
                            end else begin
                                // CPHA=0: shift on trailing edge
                                tx_shift <= {tx_shift[DATA_W-2:0], 1'b0};
                            end

                            bit_cnt <= bit_cnt + 1'b1;
                            if (bit_cnt == DATA_W - 1) begin
                                rx_data <= cpha_reg ?
                                           {rx_shift[DATA_W-2:0], miso_sync} : rx_shift;
                                done_q  <= 1'b1;
                                hold_cnt <= HOLD_CYCLES - 1;
                                state   <= ST_HOLD;
                            end
                        end
                    end else begin
                        div_cnt <= div_cnt - 8'd1;
                    end
                end

                ST_HOLD: begin
                    // CS hold time after the final trailing edge
                    if (hold_cnt <= 0) begin
                        cs_n_o <= 1'b1;
                        state  <= ST_IDLE;
                    end else begin
                        hold_cnt <= hold_cnt - 1;
                    end
                end

                default: begin
                    state  <= ST_IDLE;
                    cs_n_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
