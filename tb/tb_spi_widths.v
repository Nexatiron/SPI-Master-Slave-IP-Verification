// =============================================================================
// tb_spi_widths.v -- Parameterized DATA_W sweep (8, 16, 32 bits)
//
// Instantiates independent master/slave pairs for each width and exercises
// all four SPI modes with full-duplex directed and pseudo-random patterns.
// =============================================================================

`timescale 1ns/1ps

module width_check #(
    parameter integer DATA_W = 16,
    parameter integer ID     = 0
)(
    input  wire  clk,
    input  wire  rst_n,
    output reg   pass
);

    reg         m_start = 1'b0;
    reg  [DATA_W-1:0] m_tx;
    wire [DATA_W-1:0] m_rx;
    wire        m_done, m_busy;
    reg         cpol = 1'b0, cpha = 1'b0;
    reg  [7:0]  div  = 8'd8;

    reg  [DATA_W-1:0] s_tx;
    wire [DATA_W-1:0] s_rx;
    wire        s_rx_valid, s_busy, s_oe;

    wire mosi, miso, sclk, cs_n;

    spi_master #(.DATA_W(DATA_W)) u_m (
        .clk(clk), .rst_n(rst_n), .start(m_start), .tx_data(m_tx),
        .rx_data(m_rx), .done(m_done), .busy(m_busy),
        .cpol_i(cpol), .cpha_i(cpha), .clk_div_i(div),
        .miso_i(miso), .mosi_o(mosi), .sclk_o(sclk), .cs_n_o(cs_n)
    );

    spi_slave #(.DATA_W(DATA_W)) u_s (
        .clk(clk), .rst_n(rst_n),
        .cs_n_i(cs_n), .sclk_i(sclk), .mosi_i(mosi),
        .miso_o(miso), .miso_oe(s_oe),
        .cpol_i(cpol), .cpha_i(cpha),
        .tx_data(s_tx), .rx_data(s_rx), .rx_valid(s_rx_valid), .busy(s_busy)
    );

    integer errors = 0;
    integer frames = 0;
    reg [DATA_W-1:0] exp_m_rx, exp_s_rx;

    always @(posedge clk) begin
        if (m_done) begin
            if (m_rx !== exp_m_rx) begin
                $display("ERROR width=%0d: master rx exp=%h got=%h", DATA_W, exp_m_rx, m_rx);
                errors = errors + 1;
            end
        end
        if (s_rx_valid) begin
            if (s_rx !== exp_s_rx) begin
                $display("ERROR width=%0d: slave rx exp=%h got=%h", DATA_W, exp_s_rx, s_rx);
                errors = errors + 1;
            end else begin
                frames = frames + 1;
            end
        end
    end

    reg [DATA_W-1:0] pat_a, pat_b;
    integer d, v, m, k, cyc;
    reg [31:0] seed;

    task automatic send(
        input [DATA_W-1:0] a,
        input [DATA_W-1:0] b
    );
        begin
            @(negedge clk);
            exp_m_rx = b;
            exp_s_rx = a;
            m_tx     = a;
            s_tx     = b;
            d        = m_done;
            v        = frames;
            @(negedge clk);
            m_start  = 1'b1;
            @(negedge clk);
            m_start  = 1'b0;
            cyc      = 0;
            while ((frames == v) && cyc < 10000) begin
                @(posedge clk);
                cyc = cyc + 1;
            end
            if (frames == v) begin
                $display("ERROR width=%0d: frame timeout", DATA_W);
                errors = errors + 1;
            end
            cyc = 0;
            while ((m_busy || s_busy) && cyc < 1000) begin
                @(posedge clk);
                cyc = cyc + 1;
            end
            if (m_busy || s_busy) begin
                $display("ERROR width=%0d: busy stuck", DATA_W);
                errors = errors + 1;
            end
        end
    endtask

    initial begin
        pass     = 1'b0;
        m_tx     = {DATA_W{1'b0}};
        s_tx     = {DATA_W{1'b0}};
        exp_m_rx = {DATA_W{1'b0}};
        exp_s_rx = {DATA_W{1'b0}};
        seed     = 32'hBEEF_0000 + ID;

        wait (rst_n === 1'b1);
        repeat (2) @(posedge clk);

        for (m = 0; m < 4; m = m + 1) begin
            cpol = m[1];
            cpha = m[0];
            div  = 8'd8 + m;
            send({DATA_W{1'b0}}, {DATA_W{1'b1}});
            send({DATA_W{1'b1}}, {DATA_W{1'b0}});
            for (k = 0; k < 4; k = k + 1) begin
                pat_a = $random(seed);
                pat_b = $random(seed);
                send(pat_a, pat_b);
            end
        end

        repeat (2) @(posedge clk);
        $display("width_check DATA_W=%0d: %0d frames, %0d errors", DATA_W, frames, errors);
        pass = (errors == 0);
    end

endmodule

module tb_spi_widths;

    reg clk = 1'b0;
    always #5 clk = ~clk;

    reg   rst_n = 1'b0;
    wire [2:0] pass;

    genvar g;
    generate
        for (g = 0; g < 3; g = g + 1) begin : gen_width
            width_check #(.DATA_W(8 << g), .ID(g)) u_chk (
                .clk(clk), .rst_n(rst_n), .pass(pass[g])
            );
        end
    endgenerate

    initial begin
        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        wait (&pass === 1'b1);
        repeat (5) @(posedge clk);
        $display("--------------------------------------------------");
        $display("tb_spi_widths: all widths PASSED");
        $display("--------------------------------------------------");
        $finish;
    end

endmodule
