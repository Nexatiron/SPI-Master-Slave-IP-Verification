# SPI Master/Slave IP + Verification

A configurable, synthesizable full-duplex SPI master and slave in Verilog-2001,
with self-checking unit and system testbenches that run on both **Icarus Verilog**
and **Verilator**.

**Result:** 268 full-duplex frames pass on Icarus Verilog and Verilator, with 0 errors.

## Features

| Feature | Implementation |
|---|---|
| SPI modes | All four (CPOL/CPHA = 00, 01, 10, 11), selectable at run time |
| Transfer width | Parameterized `DATA_W` (tested at 8, 16, 32 bits; minimum 2) |
| Data order | MSB-first, full-duplex (simultaneous TX and RX) |
| SCLK rate | `SCLK period = 2 * clk_div_i` system clock cycles (`clk_div_i` clamped to >= 8) |
| Synchronization | 2-FF synchronizers on MISO (master) and CS_n/SCLK/MOSI (slave) |
| Framing | Automatic active-low CS_n with `HOLD_CYCLES` (default 4) post-frame hold |
| Slave outputs | `rx_valid` pulse per frame, `miso_oe`, optional tri-state MISO (`TRISTATE=1`) |
| Back-to-back | Assert `start` when `busy == 0`; mode/divider can change between frames |

## Files

```
rtl/spi_master.v       Configurable SPI master
rtl/spi_slave.v        Configurable SPI slave
tb/tb_spi_master.v     Unit TB: behavioral slave BFM checks MOSI, drives MISO
tb/tb_spi_slave.v      Unit TB: behavioral master BFM checks MISO, drives MOSI
tb/tb_spi_system.v     Full-system TB: delay-annotated link, scoreboards, monitors
tb/tb_spi_widths.v     DATA_W = 8/16/32 sweep across all four modes
Makefile               lint, sim, verilator, waves, clean
```

## Interfaces

### `spi_master`

| Port | Dir | Description |
|---|---|---|
| `clk`, `rst_n` | in | System clock, async active-low reset |
| `start` | in | 1-cycle pulse to begin a frame (ignored while `busy`) |
| `tx_data[DATA_W-1:0]` | in | Word to transmit, sampled at `start` |
| `rx_data[DATA_W-1:0]` | out | Received word, valid when `done` pulses |
| `done`, `busy` | out | Frame-complete pulse / transfer-in-progress flag |
| `cpol_i`, `cpha_i` | in | SPI mode, sampled at `start` |
| `clk_div_i[7:0]` | in | System clocks per SCLK half-period (values < 8 clamp to 8) |
| `miso_i` | in | Slave MISO input (2-FF synchronized) |
| `mosi_o`, `sclk_o`, `cs_n_o` | out | SPI bus outputs |

Parameters: `DATA_W = 8`, `HOLD_CYCLES = 4`. SCLK idles at `CPOL` when idle and
CS_n is high during reset/idle. MOSI holds the final bit through the CS hold
period so a synchronized slave sampling on the last trailing edge (CPHA=1)
still sees valid data.

### `spi_slave`

| Port | Dir | Description |
|---|---|---|
| `clk`, `rst_n` | in | System clock, async active-low reset |
| `cs_n_i`, `sclk_i`, `mosi_i` | in | SPI bus inputs (each 2-FF synchronized) |
| `miso_o`, `miso_oe` | out | Slave MISO data and output-enable |
| `cpol_i`, `cpha_i` | in | SPI mode, sampled on CS_n assertion |
| `tx_data[DATA_W-1:0]` | in | Word to transmit, sampled on CS_n assertion |
| `rx_data[DATA_W-1:0]`, `rx_valid` | out | Received word and 1-cycle valid pulse |
| `busy` | out | High from CS_n assertion until CS_n deassertion is synchronized |

Parameters: `DATA_W = 8`, `TRISTATE = 0` (set to 1 for tri-state `miso_o`).

### SPI mode timing

* **Leading edge** = first SCLK transition after CS_n asserts (to `~CPOL`);
  **trailing edge** = transition back to `CPOL`.
* `CPHA = 0`: sample on leading edge, shift on trailing edge.
* `CPHA = 1`: shift on leading edge (the first leading edge only presents the
  MSB, so no data is lost), sample on trailing edge.
* Divider recommendation: `clk_div_i >= 8` for board-level links with two
  synchronizer stages and trace delay; smaller values work only with tightly
  coupled, common-clock connections.

## Verification

`make sim` (Icarus) and `make verilator` (Verilator `--binary --timing`) each run
**268 full-duplex frames** with 0 errors:

* `tb_spi_master` (56 frames): behavioral slave checks every MOSI bit at the
  mode-specific sample edge and drives MISO; TB checks `rx_data`, `done`,
  `busy`, CS_n and SCLK idle polarity.
* `tb_spi_slave` (56 frames): behavioral master checks every MISO bit at the
  sample edge; TB checks `rx_data`/`rx_valid`, `busy` and `miso_oe`.
* `tb_spi_system` (84 frames): master + slave connected via 1 ns delay-annotated
  traces; scoreboards check both directions, plus idle/mode protocol monitors.
  Covers directed corner patterns (`00`, `FF`, `A5`, `5A`, `AA`, `55`, one-hot),
  back-to-back frames, dynamic mode switching and randomized stress.
* `tb_spi_widths` (72 frames): independent 8-, 16- and 32-bit master/slave pairs
  in all four modes.

### Commands

```sh
make                 # Verilator -Wall RTL lint + Icarus regression
make sim             # Icarus Verilog regression (all 4 testbenches)
make verilator       # Verilator regression (all 4 testbenches)
make lint            # Verilator -Wall lint on RTL only
make waves           # Dump build/tb_spi_system.vcd (view with GTKWave)
make clean           # Remove build artifacts
```

Requires `iverilog`/`vvp` and/or `verilator` (5.x for `--binary --timing`).
