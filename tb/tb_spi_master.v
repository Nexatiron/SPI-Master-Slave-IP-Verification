// =============================================================================
// tb_spi_master.v -- Self-checking standalone testbench for spi_master
//
// A behavioral SPI slave BFM snoops CS_n/SCLK/MOSI, checks every MOSI bit at
// the mode-specific sample edge, and drives MISO with the expected slave word.
// The TB then checks rx_data, done, busy, CS_n and SCLK idle polarity.
// =============================================================================

`timescale 1ns/1ps

module tb_spi_master;

    parameter integer DATA_W = 8;

    reg                    clk = 1'b0;
    always #5 clk = ~clk;   // 100 MHz

    reg                    rst_n;
    reg                    start;
    reg  [DATA_W-1:0]      tx_data;
    wire [DATA_W-1:0]      rx_data;
    wire                   done;
    wire                   busy;
    reg                    cpol_i;
    reg                    cpha_i;
    reg  [7:0]             clk_div_i;
    reg                    miso_i;
    wire                   mosi_o;
    wire                   sclk_o;
    wire                   cs_n_o;

    spi_master #(
        .DATA_W      (DATA_W),
        .HOLD_CYCLES (4)
    ) dut (
        .clk       (clk),
        .rst_n     (rst_n),
        .start     (start),
        .tx_data   (tx_data),
        .rx_data   (rx_data),
        .done      (done),
        .busy      (busy),
        .cpol_i    (cpol_i),
        .cpha_i    (cpha_i),
        .clk_div_i (clk_div_i),
        .miso_i    (miso_i),
        .mosi_o    (mosi_o),
        .sclk_o    (sclk_o),
        .cs_n_o    (cs_n_o)
    );

    integer errors = 0;
    integer frames = 0;

    // Expectations set by the stimulus before each frame begins
    reg [DATA_W-1:0] exp_mosi;
    reg [DATA_W-1:0] exp_miso;
    reg              exp_cpol;
    reg              exp_cpha;

    // -------------------------------------------------------------------------
    // Behavioral SPI slave BFM (checks MOSI, drives MISO)
    // -------------------------------------------------------------------------
    task automatic spi_slave_bfm(
        input [DATA_W-1:0] m_tx,
        input [DATA_W-1:0] s_tx,
        input              cpol,
        input              cpha
    );
        reg [DATA_W-1:0] sh;
        integer idx;
        reg first;
        reg lead, trail;
        begin : bfm
            sh    = s_tx;
            idx   = 0;
            first = 1'b1;
            miso_i = sh[DATA_W-1]; // valid before the first leading edge

            forever begin
                @(posedge sclk_o or negedge sclk_o);
                #1;
                lead  = (sclk_o !== cpol); // SCLK moved away from idle level
                trail = (sclk_o === cpol); // SCLK returned to idle level

                // Sample edge: verify MOSI bit (MSB first)
                if ((!cpha && lead) || (cpha && trail)) begin
                    if (mosi_o !== m_tx[DATA_W-1-idx]) begin
                        $display("ERROR %0t: MOSI bit %0d exp=%b got=%b (mode %b%b)",
                                 $time, idx, m_tx[DATA_W-1-idx], mosi_o, cpol, cpha);
                        errors = errors + 1;
                    end
                end

                // Shift edge: advance MISO (CPHA=1 first edge only presents MSB)
                if ((!cpha && trail) || (cpha && lead)) begin
                    if (cpha && first) begin
                        first = 1'b0;
                    end else begin
                        sh = {sh[DATA_W-2:0], 1'b0};
                        #1;
                        miso_i = sh[DATA_W-1];
                    end
                end

                if (trail) begin
                    idx = idx + 1;
                    if (idx == DATA_W) begin
                        #1;
                        miso_i = 1'b0;
                        disable bfm;
                    end
                end
            end
        end
    endtask

    always @(negedge cs_n_o) begin
        #1;
        spi_slave_bfm(exp_mosi, exp_miso, exp_cpol, exp_cpha);
    end

    // Sanity monitor: done must only occur inside a frame
    always @(posedge clk) begin
        if (done && !busy) begin
            $display("ERROR %0t: done asserted outside a frame", $time);
            errors = errors + 1;
        end
    end

    // -------------------------------------------------------------------------
    // Stimulus
    // -------------------------------------------------------------------------
    task automatic send_frame(
        input  [DATA_W-1:0] m_tx,
        input  [DATA_W-1:0] s_tx,
        input               cpol,
        input               cpha,
        input  [7:0]        div,
        input  integer      tag
    );
        integer cyc;
        begin
            @(negedge clk);
            exp_mosi   = m_tx;
            exp_miso   = s_tx;
            exp_cpol   = cpol;
            exp_cpha   = cpha;
            cpol_i     = cpol;
            cpha_i     = cpha;
            clk_div_i  = div;
            tx_data    = m_tx;

            @(negedge clk);
            start = 1'b1;
            @(negedge clk);
            start = 1'b0;

            cyc = 0;
            while (!done && cyc < 10000) begin
                @(posedge clk);
                cyc = cyc + 1;
            end
            if (!done) begin
                $display("ERROR %0t: frame %0d timed out waiting for done", $time, tag);
                errors = errors + 1;
            end else if (rx_data !== s_tx) begin
                $display("ERROR %0t: frame %0d rx_data exp=%h got=%h",
                         $time, tag, s_tx, rx_data);
                errors = errors + 1;
            end else begin
                frames = frames + 1;
            end

            cyc = 0;
            while (busy && cyc < 1000) begin
                @(posedge clk);
                cyc = cyc + 1;
            end
            if (busy) begin
                $display("ERROR %0t: frame %0d busy never cleared", $time, tag);
                errors = errors + 1;
            end
            if (cs_n_o !== 1'b1) begin
                $display("ERROR %0t: frame %0d CS_n not high at idle", $time, tag);
                errors = errors + 1;
            end
            if (sclk_o !== cpol) begin
                $display("ERROR %0t: frame %0d SCLK idle exp=%b got=%b",
                         $time, tag, cpol, sclk_o);
                errors = errors + 1;
            end
        end
    endtask

    integer m, d, k;
    integer seed;
    reg [7:0] a, b;
    reg [15:0] rnd;

    initial begin
        rst_n     = 1'b0;
        start     = 1'b0;
        tx_data   = 8'h00;
        cpol_i    = 1'b0;
        cpha_i    = 1'b0;
        clk_div_i = 8'd8;
        miso_i    = 1'b0;
        exp_mosi  = 8'h00;
        exp_miso  = 8'h00;
        exp_cpol  = 1'b0;
        exp_cpha  = 1'b0;
        seed      = 32'h5A5A_1234;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // Directed patterns in every SPI mode with several dividers
        for (m = 0; m < 4; m = m + 1) begin
            send_frame(8'hA5, 8'h5A, m[1], m[0], 8'd8,  m*100 + 0);
            send_frame(8'h00, 8'hFF, m[1], m[0], 8'd10, m*100 + 1);
            send_frame(8'hFF, 8'h00, m[1], m[0], 8'd16, m*100 + 2);
            send_frame(8'hAA, 8'h55, m[1], m[0], 8'd8,  m*100 + 3);
            send_frame(8'h01, 8'h80, m[1], m[0], 8'd12, m*100 + 4);
            send_frame(8'h80, 8'h01, m[1], m[0], 8'd8,  m*100 + 5);

            // Randomized frames, including back-to-back transfers
            for (k = 0; k < 8; k = k + 1) begin
                rnd = $random(seed);
                a   = rnd[7:0];
                b   = rnd[15:8];
                d   = 8 + (rnd[3:0] % 9);
                send_frame(a, b, m[1], m[0], d[7:0], m*100 + 10 + k);
            end
        end

        repeat (5) @(posedge clk);
        $display("--------------------------------------------------");
        $display("tb_spi_master: %0d frames, %0d errors", frames, errors);
        $display("--------------------------------------------------");
        if (errors != 0)
            $fatal(1, "tb_spi_master FAILED");
        $display("tb_spi_master PASSED");
        $finish;
    end

endmodule
