# ProEm layout (GDS) and results

This folder holds the layout of ProEm and the numbers behind it: how much space it takes, how it
relates to the Jane Street protocol emulator challenge, and its power and performance.

| File | What it is |
| --- | --- |
| `tt_um_vertrex_star_proem.gds` | The layout (GDSII); open it in [KLayout](https://www.klayout.de/build.html) |
| `tt_um_vertrex_star_proem.lef` | The block's outline and pin positions |
| `images/` | Pictures of the layout (see [Images of the chip](#images-of-the-chip)) |

## Current state: 8 x 4 tiles, ISA v0.7.5

This is the layout of ISA v0.7.5 on **8 x 4 tiles**, built by the `gds` GitHub workflow on
11 December 2026 (commit `fd85e61`) with the Tiny Tapeout CMOS5L flow on IHP SG13CMOS5L 130 nm at
50 MHz. Timing is met at all three corners; routing, DRC, antenna and LVS are clean; and the
cocotb suite passes 9 of 9 on the routed netlist. The chip has not been fabricated yet.

v0.7.6 (chain-to-chain forwarding) has since passed the same workflow, on 13 and 14 December, and again
after the move to Tiny Tapeout's `ttihp27a` actions (LibreLane 3.1.0rc1). That flow needed one new
setting in `src/config.json`: synthesis had used an I/O pad cell as an ordinary buffer, which cannot be
placed inside a tile, so the pad cells are excluded (`EXTRA_EXCLUDED_CELLS`). The figures and files of
v0.7.6 are not in this folder yet.

v0.7.5 is v0.7.4 with one change in the line codec: the end of packet on a Manchester line, which
makes 10BASE-T transmit at 50 MHz correct (see the README and the verification report). v0.7.4 was
v0.7.2 plus the deeper buffers of v0.7.3 (a 64-entry frame buffer and a 32-entry host FIFO per
channel), the quad-SPI host link chosen by `ui[2]` at reset, and the fix to ASYNC and RECOVER
sampling found while testing that link.

| | 8 x 4, v0.7.5 (11 December) | 8 x 4, v0.7.4 (5 December) |
| --- | --- | --- |
| Top module | `tt_um_vertrex_star_proem` | same |
| Process | IHP SG13CMOS5L 130 nm (Metal1 to Metal4 plus TopMetal1) | same |
| Die | 1724.16 x 710.64 um = 1,225,260 um² | same |
| Core (area available for cells) | 1,208,170 um² | same |
| Cells after synthesis | 26,926 (the flow's count) | 26,699 |
| Cells after place and route | 36,629, not counting 65,307 fill cells | 36,242, not counting 65,387 fill cells |
| Utilisation | 50.1 % | 49.7 % |
| Clock | 50 MHz; met at every corner, 3.91 ns to spare at the slow corner | 50 MHz; met at every corner, 4.94 ns to spare |
| Power | 20.4 mW (typical corner) | 20.5 mW |
| Routing | 0 DRC violations after 6 iterations, 0 antenna violations (41 diodes), 1.42 m of wire | 0 violations after 4 iterations (36 diodes), 1.39 m of wire |
| Checks | Magic DRC 0 errors, LVS clean, gate-level tests 9 of 9 | Magic DRC 0 errors, LVS clean, precheck passed |

The change itself is small: about 230 more cells after synthesis, against 49 in the local
synthesis estimate (the flow's synthesis settings differ), and 387 more after place and route, most
of them timing-repair buffers. Power is unchanged.

Where the cell area went (8 x 4, v0.7.5):

| Cell class | Count | Area (um²) | Share |
| --- | ---: | ---: | ---: |
| Flip-flops | 4,700 | 230,247 | 38 % |
| Combinational logic | 21,267 | 241,433 | 40 % |
| Timing repair buffers (most of them fix hold time) | 9,008 | 115,688 | 19 % |
| Clock tree | 625 | 12,001 | 2 % |
| Inverters, buffers, antenna diodes | 1,029 | 5,634 | 1 % |
| **Total** | **36,629** | **605,003** | **100 %** |

The flow also reports max-slew warnings (193 pins at the typical corner, 1,382 at the slow corner)
and 316 max-fanout warnings (v0.7.4: 175, 1,117 and 317). They are design-rule warnings, not
timing failures: timing analysis already includes the slow transitions and is met at every corner,
and the flow passes. The pins are on high-fanout nets, driven by the buffers the flow adds to split
fanout; a tighter `MAX_FANOUT_CONSTRAINT` in `src/config.json` would reduce them if wanted. The run
also logs 1,001 "missing route to pin" warnings from the resizer after global routing, before
detailed routing; v0.7.4's run logged the same 1,001, and the final checks find no critical
disconnected pins.

**Why the slow-corner margin went from 4.94 to 3.91 ns.** Not because of the new logic: the
line codec's paths, the new end-of-packet adder among them, all have 8.0 ns or more to spare. The
worst paths now start at channel A's branch-rule registers (`brancher.ruleBlock`) and end in the
END block's match window (`end_block.window`) and the header counters; the next, at 4.41 ns, is
channel B's `brancher.in_frame` to the frame chain's in-flight count. v0.7.4's worst path, into
the frame buffer's occupancy count, is no longer among the worst. The worst path is 25 gates of
logic, 23 buffers that carry the branch-rule signals to the many places that use them (7.2 ns of
the 16.9 ns), and two hold-delay cells (1.3 ns). None of this logic changed in v0.7.5; a change
anywhere moves the placement, and with it which high-fanout nets end up long. 3.91 ns is still
20 % of the clock period, and the slow corner would run to 62 MHz.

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
| Stretch: 10 Mbit Ethernet | Receive (Manchester decoded on chip) and, from v0.7.5, transmit at 50 MHz: a bit is 5 clocks, split 40 and 60 ns, which is within 802.3's transmit jitter limit |
| Extra | PS/2; full SWD host; JTAG on both channels (added after the RTL froze, from existing instructions); CAN-style arbitration; two channels at once; host link over the UART pins (auto-baud) or quad SPI |
| Programmability | Frames described in instruction bytes, plus chain-to-chain forwarding (v0.7.6) and `BRANCH` rules that change a frame's direction or abort it from a received field or a read-back mismatch |
| Area | 8 x 4 tiles, as the updated rules allow; 50.1 % utilisation for v0.7.5 (49.7 % for v0.7.4, 32.4 % for v0.7.2; v0.7.1 fitted the original 6 x 4 at 43 %) |
| Process: CMOS5L | Built on the CMOS5L template; the `gds` workflow uses the same flow |
| Full RTL to GDS with timing closure | Done: v0.7.5 at 8 x 4 meets timing at every corner, with DRC, antenna and LVS clean and gate-level tests passing (v0.7.4 also passed the precheck) |
| Verification | Pin-level tests for every standard, including 16 more in `t_standards` and SWD and JTAG against target models; 1,800 random programs; 600 random branch programs; cocotb on RTL and gate level; a second simulator (Verilator) with 98 % line coverage; sigrok decoding of the standards waveforms; a formal proof of each of the 18 blocks, four more of the line codec's data (timed lines, SPI, I2C and target), and mutation testing |

How it differs from the brief: the brief describes a tiny CPU running firmware. ProEm lets the
host describe a frame (START, headers, MAIN, END), does line coding (NRZI, Manchester, bit
stuffing, I2C conditions) in hardware, and reacts within a frame through two branch rules per
channel. Every bit has exact timing and both channels run in parallel.

Jane Street pay to fabricate the winning designs, so the entry does not need a paid Tiny
Tapeout submission.

## Power

Estimated by OpenROAD on the routed 8 x 4 layout of v0.7.5, with extracted wiring, at 50 MHz.

| Corner | Flip-flops | Logic | Clock tree | Total |
| --- | ---: | ---: | ---: | ---: |
| Typical: 1.20 V, 25 °C | 13.19 mW | 3.01 mW | 4.17 mW | **20.4 mW** |
| Slow: 1.08 V, 125 °C | 10.51 mW | 2.33 mW | 3.23 mW | 16.1 mW |
| Fast: 1.32 V, -40 °C | 16.08 mW | 3.69 mW | 5.38 mW | 25.2 mW |

* About 17 mA from the 1.2 V core supply; leakage is about 0.04 mW (0.15 mW at the fast corner).
* About 84 % of the power is the flip-flops and the clock that reaches them, so idle and busy power
  are close.
* This is a vectorless estimate (default switching rates), so it is pessimistic for logic that is
  mostly idle.
* v0.7.4 was 20.5 mW typical; v0.7.2 was 10.5 mW. The rise from v0.7.2 is the roughly 1,900 extra flip-flops of v0.7.3's deeper
  buffers and the larger clock tree that feeds them; the quad-SPI block adds about 45 flip-flops.
  The pre-layout estimate of 13 to 15 mW was too low.

## Performance

Timing after routing of the 8 x 4 layout of v0.7.5, at a 50 MHz (20 ns) clock.

| Corner | Setup slack | Hold slack | Maximum clock |
| --- | ---: | ---: | ---: |
| Typical: 1.20 V, 25 °C | 9.88 ns | 0.29 ns | 99 MHz |
| Slow: 1.08 V, 125 °C | 3.91 ns | 0.60 ns | 62 MHz |
| Fast: 1.32 V, -40 °C | 12.5 ns | 0.08 ns | 133 MHz |

The CMOS5L flow only enforces the typical corner; this layout meets all three. v0.7.4 had 10.4,
4.94 and 12.6 ns of setup slack, v0.7.2 10.4, 4.76 and 12.9 ns, and v0.7.1 on 6 x 4 had 9.8, 3.8 and 12.4 ns. How the slow corner was first closed is described in
[docs/verification_report.pdf](../docs/verification_report.pdf).

Protocol speeds at 50 MHz:

| Standard | Speed |
| --- | --- |
| UART | Any common baud rate, up to a few Mbaud |
| SPI controller | SCK = 50 MHz / (2 x DIV); tested to 6.25 MHz |
| I2C controller | Tested from 1 MHz to 6.25 MHz SCL; covers 100 kHz, 400 kHz and 1 MHz modes |
| I2C target | Tested at 417 kHz and 1 MHz SCL |
| USB low speed | 1.5 Mbit/s |
| 10BASE-T | 10 Mbit/s receive and transmit (transmit from v0.7.5, fed over quad SPI) |
| PS/2 | Full speed |
| CAN-style arbitration | Tested at 1 Mbit/s; needs at least 8 clocks per bit |

Host links: on the UART pins, instructions in at any rate from 1 clock per bit up and results out at
up to 12.5 Mbaud (`LINK` 4), about 5 Mbit/s of returned data. On the quad-SPI link (v0.7.4), SCK up
to 8.3 MHz, about 3.9 Mbyte/s each way, enough to return a full-size 10BASE-T frame. `DATA` can
stream while a frame runs; a fixed-timing line keeps up when each entry lasts longer on the line
than its time on the instruction link. Pad and pin multiplexer speed limits for the shuttle have not
been checked.

## Checks

| Check | v0.7.5, 8 x 4 | v0.7.4, 8 x 4 |
| --- | --- | --- |
| Verilator lint (`-Wall`) | Clean, with reviewed waivers | Clean, with reviewed waivers |
| Pin-level suite (CXXRTL) | All pass on both host links, plus 10BASE-T transmit (`t_ethernet_tx`) | All pass on both host links |
| Formal proofs (SymbiYosys) | Seventeen, all proven; mutation testing of the change in the verification report | Seventeen |
| Detailed routing, antenna, DRC, LVS, timing | 0 violations; DRC 0 errors; LVS clean; timing met at every corner (`gds` job) | same |
| Tiny Tapeout precheck | Not yet reported for this run | Passed |
| cocotb, gate level | 9 of 9 on the routed netlist (`gl_test` job), including the 10BASE-T ARP exchange | 8 of 8 on the synthesised netlist |

## Images of the chip

### Whole block

![Whole layout, 8 x 4 tiles](images/layout_full.png)

1724 x 711 um, v0.7.5, showing the routing metals only: red is Metal1 (with the cells' own wiring),
blue Metal2, yellow Metal3, green Metal4, and the regular bright green vertical stripes are the
power straps. The logic fills about the left 93 % of the core, in three clusters the placer
formed from connectivity; the strip on the far right is filler. The arrangement differs from
v0.7.4's, though only the line codec changed: placement starts again on every run.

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
