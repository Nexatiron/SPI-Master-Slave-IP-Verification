// =============================================================================
// tb_spi_slave.v -- Self-checking standalone testbench for spi_slave
//
// A behavioral SPI master BFM generates CS_n/SCLK/MOSI for all four modes,
// checks every MISO bit at the mode-specific sample edge, and the TB checks
// rx_data/rx_valid, busy and miso_oe at frame boundaries.
// =============================================================================

`timescale 1ns/1ps

module tb_spi_slave;

    parameter integer DATA_W = 8;

    reg                    clk = 1'b0;
    always #5 clk = ~clk;   // 100 MHz

    reg                    rst_n;
    reg                    cs_n;
    reg                    sclk;
    reg                    mosi;
    wire                   miso_o;
    wire                   miso_oe;
    reg                    cpol_i;
    reg                    cpha_i;
    reg  [DATA_W-1:0]      tx_data;
    wire [DATA_W-1:0]      rx_data;
    wire                   rx_valid;
    wire                   busy;

    spi_slave #(
        .DATA_W   (DATA_W),
        .TRISTATE (0)
    ) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .cs_n_i   (cs_n),
        .sclk_i   (sclk),
        .mosi_i   (mosi),
        .miso_o   (miso_o),
        .miso_oe  (miso_oe),
        .cpol_i   (cpol_i),
        .cpha_i   (cpha_i),
        .tx_data  (tx_data),
        .rx_data  (rx_data),
        .rx_valid (rx_valid),
        .busy     (busy)
    );

    integer errors = 0;
    integer frames = 0;
    reg [DATA_W-1:0] exp_rx;

    // -------------------------------------------------------------------------
    // Scoreboard for slave receive
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (rx_valid) begin
            if (rx_data !== exp_rx) begin
                $display("ERROR %0t: slave rx_data exp=%h got=%h", $time, exp_rx, rx_data);
                errors = errors + 1;
            end else begin
                frames = frames + 1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Behavioral SPI master BFM (drives CS/SCLK/MOSI, checks MISO)
    // -------------------------------------------------------------------------
    task automatic spi_master_bfm(
        input [DATA_W-1:0] m_tx,
        input [DATA_W-1:0] s_tx,
        input              cpol,
        input              cpha,
        input [7:0]        div
    );
        reg [DATA_W-1:0] sh;
        integer i;
        begin
            sh   = m_tx;
            sclk = cpol;
            @(negedge clk);
            cs_n = 1'b0;
            mosi = sh[DATA_W-1];
            repeat (div) @(negedge clk);   // CS setup before first edge

            for (i = 0; i < DATA_W; i = i + 1) begin
                // Leading edge: move SCLK away from CPOL
                sclk = ~cpol;
                if (cpha && i != 0) begin
                    sh   = {sh[DATA_W-2:0], 1'b0};
                    mosi = sh[DATA_W-1];
                end
                repeat (div) @(negedge clk);
                if (!cpha && (miso_o !== s_tx[DATA_W-1-i])) begin
                    $display("ERROR %0t: MISO bit %0d exp=%b got=%b (mode %b%b)",
                             $time, i, s_tx[DATA_W-1-i], miso_o, cpol, cpha);
                    errors = errors + 1;
                end

                // Trailing edge: return SCLK to CPOL
                sclk = cpol;
                if (cpha && (miso_o !== s_tx[DATA_W-1-i])) begin
                    $display("ERROR %0t: MISO bit %0d exp=%b got=%b (mode %b%b)",
                             $time, i, s_tx[DATA_W-1-i], miso_o, cpol, cpha);
                    errors = errors + 1;
                end
                if (!cpha) begin
                    sh   = {sh[DATA_W-2:0], 1'b0};
                    mosi = sh[DATA_W-1];
                end
                repeat (div) @(negedge clk);
            end

            @(negedge clk);
            cs_n = 1'b1;
            repeat (6) @(negedge clk);
        end
    endtask

    task automatic run_frame(
        input [DATA_W-1:0] m_tx,
        input [DATA_W-1:0] s_tx,
        input              cpol,
        input              cpha,
        input [7:0]        div,
        input integer      tag
    );
        integer f_before, cyc;
        begin
            @(negedge clk);
            exp_rx   = m_tx;
            cpol_i   = cpol;
            cpha_i   = cpha;
            tx_data  = s_tx;
            f_before = frames;

            spi_master_bfm(m_tx, s_tx, cpol, cpha, div);

            cyc = 0;
            while (frames == f_before && cyc < 200) begin
                @(posedge clk);
                cyc = cyc + 1;
            end
            if (frames == f_before) begin
                $display("ERROR %0t: frame %0d rx_valid missing", $time, tag);
                errors = errors + 1;
            end
            if (busy !== 1'b0) begin
                $display("ERROR %0t: frame %0d busy still asserted", $time, tag);
                errors = errors + 1;
            end
            if (miso_oe !== 1'b0) begin
                $display("ERROR %0t: frame %0d miso_oe still asserted", $time, tag);
                errors = errors + 1;
            end
        end
    endtask

    integer m, k;
    integer seed;
    reg [15:0] rnd;
    reg [7:0] div_r;

    initial begin
        rst_n   = 1'b0;
        cs_n    = 1'b1;
        sclk    = 1'b0;
        mosi    = 1'b0;
        cpol_i  = 1'b0;
        cpha_i  = 1'b0;
        tx_data = 8'h00;
        exp_rx  = 8'h00;
        seed    = 32'hA55A_4321;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        for (m = 0; m < 4; m = m + 1) begin
            run_frame(8'hA5, 8'h5A, m[1], m[0], 8'd8,  m*100 + 0);
            run_frame(8'h00, 8'hFF, m[1], m[0], 8'd10, m*100 + 1);
            run_frame(8'hFF, 8'h00, m[1], m[0], 8'd16, m*100 + 2);
            run_frame(8'hAA, 8'h55, m[1], m[0], 8'd8,  m*100 + 3);
            run_frame(8'h01, 8'h80, m[1], m[0], 8'd12, m*100 + 4);
            run_frame(8'h80, 8'h01, m[1], m[0], 8'd8,  m*100 + 5);

            for (k = 0; k < 8; k = k + 1) begin
                rnd   = $random(seed);
                div_r = 8 + (rnd[3:0] % 9);
                run_frame(rnd[7:0], rnd[15:8], m[1], m[0], div_r, m*100 + 10 + k);
            end
        end

        repeat (5) @(posedge clk);
        $display("--------------------------------------------------");
        $display("tb_spi_slave: %0d frames, %0d errors", frames, errors);
        $display("--------------------------------------------------");
        if (errors != 0)
            $fatal(1, "tb_spi_slave FAILED");
        $display("tb_spi_slave PASSED");
        $finish;
    end

endmodule
