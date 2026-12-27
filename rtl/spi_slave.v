// =============================================================================
// spi_slave.v -- Configurable full-duplex SPI Slave (MSB-first)
//
// Features:
//   * All four SPI modes (CPOL/CPHA) selectable at run time (sampled on CS_n
//     assertion)
//   * 2-FF synchronizers on CS_n, SCLK and MOSI for safe board-level operation
//   * Interrupt/valid pulse (rx_valid) at the end of each frame
//   * Optional tri-state MISO output (TRISTATE = 1), plus miso_oe for external
//     bus control
//   * tx_data is sampled on CS_n assertion; back-to-back frames supported
//
// The edge/sampling convention matches spi_master.v exactly.
// =============================================================================

`timescale 1ns/1ps

module spi_slave #(
    parameter integer DATA_W   = 8,  // transfer width in bits (>= 2)
    parameter integer TRISTATE = 0   // 1: tri-state miso_o when deselected
)(
    input  wire                  clk,
    input  wire                  rst_n,

    input  wire                  cs_n_i,
    input  wire                  sclk_i,
    input  wire                  mosi_i,
    output wire                  miso_o,
    output wire                  miso_oe,

    input  wire                  cpol_i,     // sampled at CS_n assertion
    input  wire                  cpha_i,     // sampled at CS_n assertion

    input  wire [DATA_W-1:0]     tx_data,    // sampled at CS_n assertion
    output reg  [DATA_W-1:0]     rx_data,
    output reg                   rx_valid,   // 1-cycle pulse at frame end
    output reg                   busy
);

    // Synchronizers (2 FF each)
    reg cs_n_meta, cs_n_sync, cs_n_dly;
    reg sclk_meta, sclk_sync, sclk_dly;
    reg mosi_meta, mosi_sync;

    reg [DATA_W-1:0]    tx_shift;
    reg [DATA_W-1:0]    rx_shift;
    integer             bit_cnt;
    reg                 cpol_reg;
    reg                 cpha_reg;
    reg                 first_edge;
    reg                 miso_oe_q;

    wire cs_fall      =  cs_n_dly & ~cs_n_sync;
    wire cs_rise      = ~cs_n_dly &  cs_n_sync;
    wire sclk_posedge =  sclk_sync & ~sclk_dly;
    wire sclk_negedge = ~sclk_sync &  sclk_dly;

    assign miso_oe = miso_oe_q;
    generate
        if (TRISTATE != 0) begin : gen_tristate
            assign miso_o = miso_oe_q ? tx_shift[DATA_W-1] : 1'bz;
        end else begin : gen_pushpull
            assign miso_o = miso_oe_q ? tx_shift[DATA_W-1] : 1'b0;
        end
    endgenerate

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cs_n_meta  <= 1'b1;
            cs_n_sync  <= 1'b1;
            cs_n_dly   <= 1'b1;
            sclk_meta  <= 1'b0;
            sclk_sync  <= 1'b0;
            sclk_dly   <= 1'b0;
            mosi_meta  <= 1'b0;
            mosi_sync  <= 1'b0;
            tx_shift   <= {DATA_W{1'b0}};
            rx_shift   <= {DATA_W{1'b0}};
            rx_data    <= {DATA_W{1'b0}};
            bit_cnt    <= 0;
            cpol_reg   <= 1'b0;
            cpha_reg   <= 1'b0;
            first_edge <= 1'b0;
            miso_oe_q  <= 1'b0;
            rx_valid   <= 1'b0;
            busy       <= 1'b0;
        end else begin
            // Synchronize asynchronous SPI inputs into the system clock domain
            cs_n_meta <= cs_n_i;
            cs_n_sync <= cs_n_meta;
            cs_n_dly  <= cs_n_sync;

            sclk_meta <= sclk_i;
            sclk_sync <= sclk_meta;
            sclk_dly  <= sclk_sync;

            mosi_meta <= mosi_i;
            mosi_sync <= mosi_meta;

            rx_valid <= 1'b0;

            if (cs_fall) begin
                // Begin a frame: load MISO shift register before first edge
                tx_shift   <= tx_data;
                rx_shift   <= {DATA_W{1'b0}};
                bit_cnt    <= 0;
                first_edge <= 1'b1;
                cpol_reg   <= cpol_i;
                cpha_reg   <= cpha_i;
                miso_oe_q  <= 1'b1;
                busy       <= 1'b1;
            end else if (cs_rise) begin
                miso_oe_q <= 1'b0;
                busy      <= 1'b0;
            end else if (!cs_n_sync) begin
                // Leading/trailing edges are relative to CPOL
                if (((cpol_reg == 1'b0) && sclk_posedge) ||
                    ((cpol_reg == 1'b1) && sclk_negedge)) begin : leading_edge
                    if (!cpha_reg) begin
                        // CPHA=0: sample on leading edge
                        rx_shift <= {rx_shift[DATA_W-2:0], mosi_sync};
                    end else begin
                        // CPHA=1: shift on leading edge (first edge presents MSB)
                        if (first_edge)
                            first_edge <= 1'b0;
                        else
                            tx_shift <= {tx_shift[DATA_W-2:0], 1'b0};
                    end
                end

                if (((cpol_reg == 1'b0) && sclk_negedge) ||
                    ((cpol_reg == 1'b1) && sclk_posedge)) begin : trailing_edge
                    if (cpha_reg) begin
                        // CPHA=1: sample on trailing edge
                        rx_shift <= {rx_shift[DATA_W-2:0], mosi_sync};
                    end else begin
                        // CPHA=0: shift on trailing edge
                        tx_shift <= {tx_shift[DATA_W-2:0], 1'b0};
                    end

                    bit_cnt <= bit_cnt + 1'b1;
                    if (bit_cnt == DATA_W - 1) begin
                        rx_data  <= cpha_reg ?
                                    {rx_shift[DATA_W-2:0], mosi_sync} : rx_shift;
                        rx_valid <= 1'b1;
                    end
                end
            end
        end
    end

endmodule
