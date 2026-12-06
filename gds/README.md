# ProEm layout (GDS) and results

This folder holds the layout of ProEm and the numbers behind it: how much space it takes, how it
relates to the Jane Street protocol emulator challenge, and its power and performance.

| File | What it is |
| --- | --- |
| `tt_um_vertrex_star_proem.gds` | The layout (GDSII); open it in [KLayout](https://www.klayout.de/build.html) |
| `tt_um_vertrex_star_proem.lef` | The block's outline and pin positions |
| `images/` | Pictures of the layout (see [Images of the chip](#images-of-the-chip)) |

## Current state: 8 x 4 tiles, ISA v0.7.4

This is the layout of ISA v0.7.4 on **8 x 4 tiles**, built by the `gds` GitHub workflow on
5 December 2026 (commit `9baffac`) with the Tiny Tapeout CMOS5L flow on IHP SG13CMOS5L 130 nm at
50 MHz. Timing is met at all three corners, routing, DRC, antenna and LVS are clean, and the Tiny
Tapeout precheck passes. The chip has not been fabricated yet.

v0.7.4 is v0.7.2 plus the deeper buffers of v0.7.3 (a 64-entry frame buffer and a 32-entry host
FIFO per channel), the quad-SPI host link chosen by `ui[2]` at reset, and the fix to ASYNC and
RECOVER sampling found while testing that link. v0.7.2 itself was v0.7.1 plus the five corrections
from the second verification round and the move of the host UART to the Tiny Tapeout UART pins
(RX on `ui_in[3]`, TX on `uo_out[4]`).

| | 8 x 4, v0.7.4 (5 December) | 8 x 4, v0.7.2 (27 November) |
| --- | --- | --- |
| Top module | `tt_um_vertrex_star_proem` | same |
| Process | IHP SG13CMOS5L 130 nm (Metal1 to Metal4 plus TopMetal1) | same |
| Die | 1724.16 x 710.64 um = 1,225,260 um² | same |
| Core (area available for cells) | 1,208,170 um² | same |
| Cells after synthesis | 26,699 (the flow's count) | 19,417 |
| Cells after place and route | 36,242, not counting 65,387 fill cells | 26,069, not counting 76,327 fill cells |
| Utilisation | 49.7 % | 32.4 % |
| Clock | 50 MHz; met at every corner, 4.94 ns to spare at the slow corner | 50 MHz; met at every corner, 4.76 ns to spare |
| Power | 20.5 mW (typical corner) | 10.5 mW |
| Routing | 0 DRC violations after 4 iterations, 0 antenna violations (36 diodes), 1.39 m of wire | 0 violations after 6 iterations (46 diodes), 1.01 m of wire |
| Checks | Magic DRC 0 errors, LVS clean, precheck passed | Magic DRC 0 errors, LVS clean, gate-level tests pass |

The deeper buffers add about 1,900 flip-flops and the quad-SPI link about 130 cells. Utilisation
goes from 32.4 % to 49.7 %, close to the 49 % estimated before the run, and the wire grows by 37 %.
The slow-corner margin did not shrink: 4.94 ns against 4.76 ns.

Where the cell area went (8 x 4, v0.7.4):

| Cell class | Count | Area (um²) | Share |
| --- | ---: | ---: | ---: |
| Flip-flops | 4,700 | 230,247 | 38 % |
| Combinational logic | 21,031 | 238,634 | 40 % |
| Timing repair buffers (most of them fix hold time) | 8,848 | 114,236 | 19 % |
| Clock tree | 637 | 12,175 | 2 % |
| Inverters, buffers, antenna diodes | 1,026 | 5,617 | 1 % |
| **Total** | **36,242** | **600,909** | **100 %** |

The flow also reports max-slew warnings (175 pins at the typical corner, 1,117 at the slow corner)
and 317 max-fanout warnings (v0.7.2: 163, 1,081 and 202). They are design-rule warnings, not
timing failures: timing analysis already includes the slow transitions and is met at every corner,
and the flow passes. The pins are on high-fanout nets, driven by the buffers the flow adds to split
fanout; a tighter `MAX_FANOUT_CONSTRAINT` in `src/config.json` would reduce them if wanted.

The worst setup path at the slow corner starts at a protocol-pin input register, goes through
channel B's line codec into the frame buffer's write enable, and ends at the buffer's 7-bit
occupancy count (`out_buffer.used`). It is about 45 gates deep, so logic depth, not wire, sets it.
It also passes through four hold-delay cells (about 2.7 ns) that the flow added for shorter paths
sharing part of it; without them the slack would be about 7.6 ns.

To refresh this folder after another `gds` run: download the run's `tt_submission` artifact and
copy `tt_um_vertrex_star_proem.gds` and `.lef` from its `tt_submission/` folder here; the figures
are in `runs/wokwi/final/metrics.json` in the `GDS_logs` artifact.

## Jane Street challenge

The [Jane Street protocol emulator ASIC competition](https://blog.janestreet.com/protocol-emulator-asic-competition/)
(announced 10 September 2026; deadline 18 January 2027) asks for a chip that can speak real
protocols, built on IHP's CMOS5L process through Tiny Tapeout. The challenge originally set the
size at 6 x 4 tiles; the updated rules allow 8 x 4, which is the size ProEm uses from v0.7.2.
Entries start from the CMOS5L template, and the Tiny Tapeout GitHub Actions
build the GDS and run the precheck; a submission needs a passing GDS build.

| Challenge point | ProEm today |
| --- | --- |
| Required: UART, SPI, I2C | All three; SPI as controller and target; I2C as controller (with clock stretching) and as target |
| Stretch: low-speed USB | Receive and transmit, with bit stuffing and end of packet |
| Stretch: 10 Mbit Ethernet | Receive (Manchester decoded on chip); transmit is not supported at 50 MHz (a 10 Mb/s Manchester bit is 5 clocks, so its mid-bit edge falls between clocks) |
| Extra | PS/2; full SWD host; JTAG on both channels (added after the RTL froze, from existing instructions); CAN-style arbitration; two channels at once; host link over the UART pins (auto-baud) or quad SPI |
| Programmability | Frames described in instruction bytes, plus `BRANCH` rules that change a frame's direction or abort it from a received field or a read-back mismatch |
| Area | 8 x 4 tiles, as the updated rules allow; 49.7 % utilisation for v0.7.4 (32.4 % for v0.7.2; v0.7.1 fitted the original 6 x 4 at 43 %) |
| Process: CMOS5L | Built on the CMOS5L template; the `gds` workflow uses the same flow |
| Full RTL to GDS with timing closure | Done: v0.7.4 at 8 x 4 meets timing at every corner, with DRC, antenna and LVS clean and the precheck passing |
| Verification | Pin-level tests for every standard, including 16 more in `t_standards` and SWD and JTAG against target models; 1,800 random programs; 600 random branch programs; cocotb on RTL and gate level; a second simulator (Verilator) with 98 % line coverage; sigrok decoding of the standards waveforms; seventeen formal proofs covering every block, with mutation testing of each |

How it differs from the brief: the brief describes a tiny CPU running firmware. ProEm lets the
host describe a frame (START, headers, MAIN, END), does line coding (NRZI, Manchester, bit
stuffing, I2C conditions) in hardware, and reacts within a frame through two branch rules per
channel. Every bit has exact timing and both channels run in parallel.

Jane Street pay to fabricate the winning designs, so the entry does not need a paid Tiny
Tapeout submission.

## Power

Estimated by OpenROAD on the routed 8 x 4 layout of v0.7.4, with extracted wiring, at 50 MHz.

| Corner | Flip-flops | Logic | Clock tree | Total |
| --- | ---: | ---: | ---: | ---: |
| Typical: 1.20 V, 25 °C | 13.05 mW | 3.23 mW | 4.19 mW | **20.5 mW** |
| Slow: 1.08 V, 125 °C | 10.40 mW | 2.48 mW | 3.25 mW | 16.1 mW |
| Fast: 1.32 V, -40 °C | 15.91 mW | 3.84 mW | 5.42 mW | 25.2 mW |

* About 17 mA from the 1.2 V core supply; leakage is about 0.04 mW (0.15 mW at the fast corner).
* About 84 % of the power is the flip-flops and the clock that reaches them, so idle and busy power
  are close.
* This is a vectorless estimate (default switching rates), so it is pessimistic for logic that is
  mostly idle.
* v0.7.2 was 10.5 mW typical. The rise is the roughly 1,900 extra flip-flops of v0.7.3's deeper
  buffers and the larger clock tree that feeds them; the quad-SPI block adds about 45 flip-flops.
  The pre-layout estimate of 13 to 15 mW was too low.

## Performance

Timing after routing of the 8 x 4 layout of v0.7.4, at a 50 MHz (20 ns) clock.

| Corner | Setup slack | Hold slack | Maximum clock |
| --- | ---: | ---: | ---: |
| Typical: 1.20 V, 25 °C | 10.4 ns | 0.27 ns | 104 MHz |
| Slow: 1.08 V, 125 °C | 4.94 ns | 0.59 ns | 66 MHz |
| Fast: 1.32 V, -40 °C | 12.6 ns | 0.06 ns | 135 MHz |

The CMOS5L flow only enforces the typical corner; this layout meets all three. v0.7.2 had 10.4,
4.76 and 12.9 ns of setup slack, and v0.7.1 on 6 x 4 had 9.8, 3.8 and 12.4 ns. How the slow corner was first closed is described in
[docs/verification_report.pdf](../docs/verification_report.pdf).

Protocol speeds at 50 MHz:

| Standard | Speed |
| --- | --- |
| UART | Any common baud rate, up to a few Mbaud |
| SPI controller | SCK = 50 MHz / (2 x DIV); tested to 6.25 MHz |
| I2C controller | Tested from 1 MHz to 6.25 MHz SCL; covers 100 kHz, 400 kHz and 1 MHz modes |
| I2C target | Tested at 417 kHz and 1 MHz SCL |
| USB low speed | 1.5 Mbit/s |
| 10BASE-T | 10 Mbit/s receive |
| PS/2 | Full speed |
| CAN-style arbitration | Tested at 1 Mbit/s; needs at least 8 clocks per bit |

Host links: on the UART pins, instructions in at any rate from 1 clock per bit up and results out at
up to 12.5 Mbaud (`LINK` 4), about 5 Mbit/s of returned data. On the quad-SPI link (v0.7.4), SCK up
to 8.3 MHz, about 3.9 Mbyte/s each way, enough to return a full-size 10BASE-T frame. `DATA` can
stream while a frame runs; a fixed-timing line keeps up when each entry lasts longer on the line
than its time on the instruction link. Pad and pin multiplexer speed limits for the shuttle have not
been checked.

## Checks

| Check | v0.7.4, 8 x 4 | v0.7.2, 8 x 4 |
| --- | --- | --- |
| Verilator lint (`-Wall`) | Clean, with reviewed waivers | Clean, with reviewed waivers |
| Pin-level suite (CXXRTL) | All pass on both host links (UART and quad SPI) | All pass |
| Formal proofs (SymbiYosys) | Seventeen, all proven; mutation testing in the verification report | Sixteen |
| Detailed routing, antenna, DRC, LVS, timing | 0 violations; DRC 0 errors; LVS clean; timing met at every corner (`gds` job) | same |
| Tiny Tapeout precheck | Passed | Passed |
| cocotb, gate level | 8 of 8 on the synthesised CMOS5L netlist (run locally, cell timing checks off); the routed netlist is the `gl_test` job's | Passed on the routed netlist (`gl_test` job) |

## Images of the chip

### Whole block

![Whole layout, 8 x 4 tiles](images/layout_full.png)

1724 x 711 um, v0.7.4, showing the routing metals only: red is Metal1 (with the cells' own wiring),
blue Metal2, yellow Metal3, green Metal4, and the regular bright green vertical stripes are the
power straps. The logic now fills about the left 85 % of the core, in a few clusters the placer
formed from connectivity (the deeper buffers show as the dense blocks on the right); the strip on the
far right is filler.

### Close-up

![Close-up of the routing](images/layout_closeup.png)

About 40 x 22 um inside the logic: Metal1 underneath, the routing layers above it, and two
TopMetal1 power straps.

### Tiny Tapeout style

![Layout rendered in the Tiny Tapeout style](images/layout_tinytapeout_style.jpg)

The same layout as rendered by the `gds` workflow (`gds_render` artifact), the way the Tiny
Tapeout website shows projects.

## Viewing the GDS

1. Install KLayout from <https://www.klayout.de/build.html>.
2. File, Open, and choose `tt_um_vertrex_star_proem.gds`.
3. For IHP layer names and colours: File, Load Layer Properties, and choose `sg13cmos5l.lyp` from
   `ihp-sg13cmos5l/libs.tech/klayout/tech/` in the
   [IHP Open PDK](https://github.com/IHP-GmbH/IHP-Open-PDK).
4. Press `*` to show the inside of every cell.
