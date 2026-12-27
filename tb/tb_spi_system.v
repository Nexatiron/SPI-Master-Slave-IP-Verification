// =============================================================================
// tb_spi_system.v -- Full-system, self-checking randomized verification
//
// Connects spi_master and spi_slave through delay-annotated board traces and
// verifies end-to-end full-duplex data integrity for all four SPI modes,
// multiple SCLK dividers, directed data patterns and back-to-back frames.
// =============================================================================

`timescale 1ns/1ps

module tb_spi_system;

    parameter integer DATA_W = 8;

    reg                    clk = 1'b0;
    always #5 clk = ~clk;   // 100 MHz

    reg                    rst_n;

    // Master control
    reg                    m_start;
    reg  [DATA_W-1:0]      m_tx_data;
    wire [DATA_W-1:0]      m_rx_data;
    wire                   m_done;
    wire                   m_busy;
    reg                    m_cpol;
    reg                    m_cpha;
    reg  [7:0]             m_div;

    // Slave control
    reg                    s_cpol;
    reg                    s_cpha;
    reg  [DATA_W-1:0]      s_tx_data;
    wire [DATA_W-1:0]      s_rx_data;
    wire                   s_rx_valid;
    wire                   s_busy;
    wire                   s_miso_oe;

    // Board-level signals with 1 ns trace delay in each direction
    wire                   cs_n_int;
    wire                   sclk_int;
    wire                   mosi_int;
    wire                   miso_int;
    wire                   cs_n, sclk, mosi, miso;

    assign #1 cs_n = cs_n_int;
    assign #1 sclk = sclk_int;
    assign #1 mosi = mosi_int;
    assign #1 miso = miso_int;

    spi_master #(
        .DATA_W      (DATA_W),
        .HOLD_CYCLES (4)
    ) u_master (
        .clk       (clk),
        .rst_n     (rst_n),
        .start     (m_start),
        .tx_data   (m_tx_data),
        .rx_data   (m_rx_data),
        .done      (m_done),
        .busy      (m_busy),
        .cpol_i    (m_cpol),
        .cpha_i    (m_cpha),
        .clk_div_i (m_div),
        .miso_i    (miso),
        .mosi_o    (mosi_int),
        .sclk_o    (sclk_int),
        .cs_n_o    (cs_n_int)
    );

    spi_slave #(
        .DATA_W   (DATA_W),
        .TRISTATE (0)
    ) u_slave (
        .clk      (clk),
        .rst_n    (rst_n),
        .cs_n_i   (cs_n),
        .sclk_i   (sclk),
        .mosi_i   (mosi),
        .miso_o   (miso_int),
        .miso_oe  (s_miso_oe),
        .cpol_i   (s_cpol),
        .cpha_i   (s_cpha),
        .tx_data  (s_tx_data),
        .rx_data  (s_rx_data),
        .rx_valid (s_rx_valid),
        .busy     (s_busy)
    );

    integer errors = 0;
    integer frames = 0;
    integer m_done_cnt = 0;
    integer s_valid_cnt = 0;

    reg [DATA_W-1:0] exp_m_rx;
    reg [DATA_W-1:0] exp_s_rx;

    // -------------------------------------------------------------------------
    // Scoreboards
    // -------------------------------------------------------------------------
    always @(posedge clk) begin
        if (m_done) begin
            m_done_cnt = m_done_cnt + 1;
            if (m_rx_data !== exp_m_rx) begin
                $display("ERROR %0t: master rx exp=%h got=%h", $time, exp_m_rx, m_rx_data);
                errors = errors + 1;
            end
        end
        if (s_rx_valid) begin
            s_valid_cnt = s_valid_cnt + 1;
            if (s_rx_data !== exp_s_rx) begin
                $display("ERROR %0t: slave rx exp=%h got=%h", $time, exp_s_rx, s_rx_data);
                errors = errors + 1;
            end
        end
    end

    // Idle-state protocol checks (allow for board + synchronizer latency)
    integer idle_cnt = 0;
    always @(posedge clk) begin
        if (rst_n) begin
            #2;
            if (m_busy) begin
                idle_cnt = 0;
            end else begin
                if (cs_n !== 1'b1) begin
                    $display("ERROR %0t: CS_n not high while master idle", $time);
                    errors = errors + 1;
                end
                if (sclk !== m_cpol) begin
                    $display("ERROR %0t: SCLK idle exp=%b got=%b (CPOL=%b)",
                             $time, m_cpol, sclk, m_cpol);
                    errors = errors + 1;
                end
                if (idle_cnt == 8 && (s_busy || s_miso_oe)) begin
                    $display("ERROR %0t: slave failed to return to idle", $time);
                    errors = errors + 1;
                end
                idle_cnt = idle_cnt + 1;
            end
        end
    end

    // -------------------------------------------------------------------------
    // Frame stimulus (supports back-to-back transfers)
    // -------------------------------------------------------------------------
    task automatic send_frame(
        input  [DATA_W-1:0] m_tx,
        input  [DATA_W-1:0] s_tx,
        input               cpol,
        input               cpha,
        input  [7:0]        div,
        input  integer      tag
    );
        integer d_before, v_before, cyc;
        begin
            @(negedge clk);
            exp_m_rx  = s_tx;
            exp_s_rx  = m_tx;
            m_cpol    = cpol;
            m_cpha    = cpha;
            s_cpol    = cpol;
            s_cpha    = cpha;
            m_div     = div;
            s_tx_data = s_tx;
            m_tx_data = m_tx;
            d_before  = m_done_cnt;
            v_before  = s_valid_cnt;

            @(negedge clk);
            m_start = 1'b1;
            @(negedge clk);
            m_start = 1'b0;

            cyc = 0;
            while ((m_done_cnt == d_before || s_valid_cnt == v_before) && cyc < 10000) begin
                @(posedge clk);
                cyc = cyc + 1;
            end
            if (m_done_cnt == d_before) begin
                $display("ERROR %0t: frame %0d master done missing", $time, tag);
                errors = errors + 1;
            end
            if (s_valid_cnt == v_before) begin
                $display("ERROR %0t: frame %0d slave rx_valid missing", $time, tag);
                errors = errors + 1;
            end

            cyc = 0;
            while ((m_busy || s_busy) && cyc < 1000) begin
                @(posedge clk);
                cyc = cyc + 1;
            end
            if (m_busy || s_busy) begin
                $display("ERROR %0t: frame %0d busy stuck", $time, tag);
                errors = errors + 1;
            end
            frames = frames + 1;
        end
    endtask

    integer m, k;
    integer seed;
    reg [23:0] rnd;
    reg [7:0] div_r;

    initial begin
`ifdef WAVE_DUMP
        $dumpfile("build/tb_spi_system.vcd");
        $dumpvars(0, tb_spi_system);
`endif
        rst_n     = 1'b0;
        m_start   = 1'b0;
        m_tx_data = 8'h00;
        m_cpol    = 1'b0;
        m_cpha    = 1'b0;
        m_div     = 8'd8;
        s_cpol    = 1'b0;
        s_cpha    = 1'b0;
        s_tx_data = 8'h00;
        exp_m_rx  = 8'h00;
        exp_s_rx  = 8'h00;
        seed      = 32'h1234_ABCD;

        repeat (4) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        // Directed corner cases in all four modes
        for (m = 0; m < 4; m = m + 1) begin
            send_frame(8'h00, 8'hFF, m[1], m[0], 8'd8,  m*100 + 0);
            send_frame(8'hFF, 8'h00, m[1], m[0], 8'd8,  m*100 + 1);  // back-to-back
            send_frame(8'hA5, 8'h5A, m[1], m[0], 8'd10, m*100 + 2);
            send_frame(8'h80, 8'h01, m[1], m[0], 8'd16, m*100 + 3);
            send_frame(8'h01, 8'h80, m[1], m[0], 8'd12, m*100 + 4);
        end

        // Randomized stress: random modes, dividers and data, including
        // immediate back-to-back frames and dynamic mode changes.
        for (k = 0; k < 64; k = k + 1) begin
            rnd   = $random(seed);
            div_r = 8 + (rnd[19:16] % 9);
            send_frame(rnd[7:0], rnd[15:8], rnd[20], rnd[21], div_r, 1000 + k);
        end

        repeat (10) @(posedge clk);
        $display("--------------------------------------------------");
        $display("tb_spi_system: %0d frames (%0d done, %0d valid), %0d errors",
                 frames, m_done_cnt, s_valid_cnt, errors);
        $display("--------------------------------------------------");
        if (errors != 0)
            $fatal(1, "tb_spi_system FAILED");
        $display("tb_spi_system PASSED");
        $finish;
    end

endmodule
