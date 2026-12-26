# ProEm layout (GDS) and results

This folder holds the layout of ProEm and the numbers behind it: how much space it takes, how it
relates to the Jane Street protocol emulator challenge, and its power and performance.

| File | What it is |
| --- | --- |
| `tt_um_vertrex_star_proem.gds` | The layout (GDSII); open it in [KLayout](https://www.klayout.de/build.html) |
| `tt_um_vertrex_star_proem.lef` | The block's outline and pin positions |
| `images/` | Pictures of the layout (see [Images of the chip](#images-of-the-chip)) |

## Current state: 8 x 4 tiles, ISA v0.8.0

This is the layout of ISA v0.8.0 on **8 x 4 tiles**, built by the `gds` GitHub workflow on
22 December 2026 ([run](https://github.com/Vertrex-star/ProEm-Open-Source-Protocol-Emulator/actions/runs/51179960306), commit `98812b2`) with Tiny Tapeout's `ttihp27a` flow (LibreLane 3.1.0rc1) on IHP
SG13CMOS5L 130 nm at 50 MHz. Timing is met at all three corners; routing, DRC, antenna and LVS are
clean; and the cocotb suite passes 13 of 13 on the routed netlist. The chip has not been fabricated yet.

v0.8.0 adds programmable line codes (a send table and a receive table per channel) and a second
data stream for two-pin lines. v0.7.6 (chain-to-chain forwarding) passed the same workflow but its
figures were not kept, so the comparison is with v0.7.5.

| | 8 x 4, v0.8.0 (22 December) | 8 x 4, v0.7.5 (11 December) |
| --- | --- | --- |
| Top module | `tt_um_vertrex_star_proem` | same |
| Process | IHP SG13CMOS5L 130 nm (Metal1 to Metal4 plus TopMetal1) | same |
| Die | 1724.16 x 710.64 um = 1,225,260 um² | same |
| Core (area available for cells) | 1,208,170 um² | same |
| Cells after synthesis | 44,647 (the flow's count) | 26,926 |
| Cells after place and route | 53,814, not counting 53,528 fill cells | 36,629, not counting 65,307 fill cells |
| Utilisation | 69.2 % | 50.1 % |
| Clock | 50 MHz; met at every corner, 7.72 ns to spare at the slow corner | 50 MHz; met at every corner, 3.91 ns to spare |
| Power | 23.7 mW | 20.4 mW (typical corner) |
| Routing | 0 DRC violations after 4 iterations, 0 antenna violations, 2.35 m of wire | 0 violations after 6 iterations, 1.42 m of wire |
| Checks | Magic DRC 0 errors, LVS clean, gate-level tests 13 of 13 | Magic DRC 0 errors, LVS clean, gate-level tests 9 of 9 |

Not all of the growth is new logic. In the project's own synthesis script v0.8.0 is 19 % more cells
than v0.7.6. The rest comes with the change of flow: a trial run of v0.7.6 in the newer one, as far as
global routing, already gave about 45,800 cells and 58 %.

Where the cell area went (8 x 4, v0.8.0):

| Cell class | Count | Area (um²) | Share |
| --- | ---: | ---: | ---: |
| Flip-flops | 5,845 | 286,340 | 34 % |
| Combinational logic | 25,303 | 295,105 | 35 % |
| Timing repair buffers | 7,953 | 117,735 | 14 % |
| Other buffers | 12,619 | 106,523 | 13 % |
| Clock tree | 918 | 24,462 | 3 % |
| Inverters, antenna diodes | 1,176 | 6,448 | 1 % |
| **Total** | **53,814** | **836,613** | **100 %** |

The flow also reports max-slew warnings (65 pins at the typical corner, 1,969 at the slow corner)
and 14 max-fanout warnings (v0.7.5: 193, 1,382 and 316). They are design-rule warnings, not timing
failures: timing analysis already includes the slow transitions and is met at every corner.

At 69 % there is less room left than before. Another addition of this size may not route.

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
| Programmability | Frames described in instruction bytes, plus chain-to-chain forwarding (v0.7.6), loadable line codes (v0.8.0) and `BRANCH` rules that change a frame's direction or abort it from a received field or a read-back mismatch |
| Area | 8 x 4 tiles, as the updated rules allow; 69.2 % utilisation for v0.8.0 (50.1 % for v0.7.5, 49.7 % for v0.7.4, 32.4 % for v0.7.2; v0.7.1 fitted the original 6 x 4 at 43 %) |
| Process: CMOS5L | Built on the CMOS5L template; the `gds` workflow uses the same flow |
| Full RTL to GDS with timing closure | Done: v0.8.0 at 8 x 4 meets timing at every corner, with DRC, antenna and LVS clean and gate-level tests passing (v0.7.4 also passed the precheck) |
| Verification | Pin-level tests for every standard, including 16 more in `t_standards` and SWD and JTAG against target models; 1,800 random programs; 600 random branch programs; cocotb on RTL and gate level; a second simulator (Verilator) with 98 % line coverage; sigrok decoding of the standards waveforms; a formal proof of each of the 19 blocks, five more of the line codec's data (timed lines, SPI, I2C, target and the second pin), and mutation testing |

How it differs from the brief: the brief describes a tiny CPU running firmware. ProEm lets the
host describe a frame (START, headers, MAIN, END), does line coding (NRZI, Manchester, bit
stuffing, I2C conditions) in hardware, and reacts within a frame through two branch rules per
channel. Every bit has exact timing and both channels run in parallel.

Jane Street pay to fabricate the winning designs, so the entry does not need a paid Tiny
Tapeout submission.

## Power

**23.7 mW** at 50 MHz for v0.8.0, estimated by OpenROAD on the routed layout with extracted wiring: about
20 mA from the 1.2 V core supply. v0.7.5 was 20.4 mW at the typical corner. The rise is about 1,150 more
flip-flops, most of them the line-code tables, and the clock that reaches them.

For v0.7.5 the split by corner was:

| Corner (v0.7.5) | Flip-flops | Logic | Clock tree | Total |
| --- | ---: | ---: | ---: | ---: |
| Typical: 1.20 V, 25 °C | 13.19 mW | 3.01 mW | 4.17 mW | 20.4 mW |
| Slow: 1.08 V, 125 °C | 10.51 mW | 2.33 mW | 3.23 mW | 16.1 mW |
| Fast: 1.32 V, -40 °C | 16.08 mW | 3.69 mW | 5.38 mW | 25.2 mW |

* About 84 % of the power was the flip-flops and the clock that reaches them, so idle and busy power
  are close.
* This is a vectorless estimate (default switching rates), so it is pessimistic for logic that is
  mostly idle.
* v0.7.4 was 20.5 mW typical; v0.7.2 was 10.5 mW. The rise from v0.7.2 is the roughly 1,900 extra flip-flops of v0.7.3's deeper
  buffers and the larger clock tree that feeds them; the quad-SPI block adds about 45 flip-flops.
  The pre-layout estimate of 13 to 15 mW was too low.

## Performance

Timing after routing of the 8 x 4 layout of v0.8.0, at a 50 MHz (20 ns) clock.

| Corner | Setup slack | Hold slack | Maximum clock |
| --- | ---: | ---: | ---: |
| Typical: 1.20 V, 25 °C | 10.65 ns | 0.28 ns | 107 MHz |
| Slow: 1.08 V, 125 °C | 7.72 ns | 0.60 ns | 81 MHz |
| Fast: 1.32 V, -40 °C | 12.4 ns | 0.09 ns | 131 MHz |

The CMOS5L flow only enforces the typical corner; this layout meets all three. v0.7.5 had 9.88, 3.91 and 12.5 ns of setup slack, v0.7.4 10.4,
4.94 and 12.6 ns, v0.7.2 10.4, 4.76 and 12.9 ns, and v0.7.1 on 6 x 4 had 9.8, 3.8 and 12.4 ns. How the slow corner was first closed is described in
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

| Check | v0.8.0, 8 x 4 | v0.7.5, 8 x 4 |
| --- | --- | --- |
| Verilator lint (`-Wall`) | Clean, with reviewed waivers | Clean, with reviewed waivers |
| Pin-level suite (CXXRTL) | All pass on both host links | All pass on both host links |
| Formal proofs (SymbiYosys) | 24 proof files, all pass; 41 of 41 planted faults in the new logic caught | Seventeen, all proven |
| Detailed routing, antenna, DRC, LVS, timing | 0 violations; DRC 0 errors; LVS clean; timing met at every corner (`gds` job) | same |
| Tiny Tapeout precheck | Result is in the `gds` run linked above | Not recorded |
| cocotb, gate level | 13 of 13 on the routed netlist (Icarus Verilog, zero-delay cells) | 9 of 9 on the routed netlist |

## Images of the chip

### Whole block

![Whole layout, 8 x 4 tiles](images/layout_full.png)

1724 x 711 um, v0.8.0, showing the routing metals only: red is Metal1 (with the cells' own wiring),
blue Metal2, yellow Metal3, green Metal4, and the regular green vertical stripes are the power
straps. The logic now spreads over the whole core; v0.7.5 left the right-hand side to filler.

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

## Every layout so far

From v0.7.2 the project uses **8 × 4 tiles** (1724.16 × 710.64 µm, set in `info.yaml`). The
current layout is v0.8.0, built by the `gds` workflow on 22 December 2026 (commit `98812b2`) with
Tiny Tapeout's `ttihp27a` flow; the GDS, LEF and pictures are in this folder.

| | 8 × 4, v0.8.0 (22 December) | 8 × 4, v0.7.5 (11 December) | 8 × 4, v0.7.4 (5 December) | 8 × 4, v0.7.2 (27 November) | 6 × 4, v0.7.1 (14 October) |
| --- | --- | --- | --- | --- | --- |
| Die | 1724.16 × 710.64 µm (1,225,260 µm²) | same | same | same | 1289.28 × 710.64 µm (916,214 µm²) |
| Cells after synthesis | 44,647 | 26,926 (the flow's count) | 26,699 | 19,417 | 18,969 (a separate count, not like for like) |
| Cells after place and route | 53,814, not counting fill | 36,629, not counting fill | 36,242 | 26,069 | 25,612 |
| Utilisation | 69.2 % | 50.1 % | 49.7 % | 32.4 % | 43 % |
| Setup slack at 50 MHz | 10.7 ns typical, 7.72 ns slow, 12.4 ns fast | 9.88 ns typical, 3.91 ns slow, 12.5 ns fast | 10.4, 4.94, 12.6 ns | 10.4, 4.76, 12.9 ns | 9.8, 3.8, 12.4 ns |
| Hold slack | 0.28 ns typical, 0.60 ns slow, 0.09 ns fast | 0.29 ns typical, 0.60 ns slow, 0.08 ns fast | 0.27, 0.59, 0.06 ns | 0.26, 0.59, 0.07 ns | 0.29, 0.61, 0.10 ns |
| Power at 50 MHz | 23.7 mW | 20.4 mW typical | 20.5 mW | 10.5 mW | 10.2 mW |
| Routing | 0 DRC and antenna violations, 2.35 m of wire | 0 violations, 1.42 m | 0 violations, 1.39 m | 0 violations, 1.01 m | 0 violations, 1.15 m |
| Sign-off | Magic DRC 0 errors, LVS clean, gate-level tests 13 of 13 | DRC and LVS clean, gate-level tests 9 of 9 | precheck passed | gate-level tests pass | same |

The 8 × 4 die first gave the v0.7.2 logic a third more room than 6 × 4 (12 % less wire, slow-corner
margin up from 3.84 to 4.76 ns); v0.7.3 and v0.7.4 then spent some of it on deeper buffers and the
quad-SPI link without losing margin (4.94 ns). v0.7.5's layout has 3.91 ns: the worst path moved to
the branch unit's rule registers, logic v0.7.5 did not touch, because placement differs from run
to run. v0.8.0 has 7.72 ns, with a fifth more logic and Tiny Tapeout's newer flow. The slow-corner
timing work of v0.7.1 (a registered CRC input, a faster CRC update, registered FIFO and buffer
state, and setup repair after global routing in `src/config.json`) is kept, and is described in
[docs/verification_report.pdf](../docs/verification_report.pdf).

**v0.7.3: deeper buffers, and what they cost.** v0.7.2 used a third of the 8 × 4 area, so v0.7.3
spends some of the rest where the design was short: the frame buffer goes from 16 to 64 entries
and the host FIFO from 8 to 32, per channel. A 10BASE-T frame now comes back whole up to about
120 bytes (32 before; a minimum-size 64-byte frame no longer overflows), a full-size 1,518-byte
frame keeps 53 % of its bytes instead of about half, and a whole USB low-speed packet or a 256-bit
JTAG scan fits in the host FIFO before `RUN`, so it can no longer underrun.

| CMOS5L, slow corner (1.08 V, 125 °C), synthesis estimates | 16 / 8 (v0.7.2) | 32 / 16 | 64 / 32 (v0.7.3) |
| --- | --- | --- | --- |
| Cells after synthesis (`scripts/synth_ihp.sh` flow) | 18,174 | 20,320 | 24,557 |
| Cell area | 310,031 µm² | 362,322 µm² | 467,386 µm² |
| Utilisation after place and route | 32.4 % (measured) | about 38 % (estimate) | about 49 % estimated; 49.7 % measured in the v0.7.4 layout |
| Worst register-to-register path, fanout buffered, no wires | 8.47 ns | not re-run | 8.89 ns |

Making the buffers deeper also exposed a hidden limit: two counters in the frame chain that track
entries in flight were 5 bits wide, enough for 16 entries but not 64. The NMEA 0183 transmit test
caught it (32 queued entries overflowed the count and frames ran together); their width now
follows the buffer depth.

The buffers are built from flip-flops, and the only paths that grow are their read multiplexers
(16 to 64 inputs) and the pointer decode that drives them. Both FIFOs already register their output
(the frame buffer's `dout`, the host FIFO's head entry), so the longer multiplexer sits between two
flip-flops and does not join the chain or codec paths that set the clock period: the worst path in
the whole design moves by 0.4 ns (an earlier synthesis run gave 0.1 ns; ABC varies by about that much). Timed on their own (fanout buffered, no wires), the frame
buffer's longest path grows from 2.5 to 2.9 ns and the host FIFO's from 2.7 to 3.3 ns, against a
20 ns period. The v0.7.4 layout confirmed it: 4.94 ns of slow-corner slack after routing, against
4.76 ns for v0.7.2. The fallbacks below were not needed. If it falls short:
(1) let the flow's setup repair run again (it already runs after global routing), (2) split each read
multiplexer into a registered first stage of 16 and a 4-way second stage, which costs one clock of
read latency and needs the FIFO proofs re-run, or (3) move the frame buffers into an IHP SRAM macro,
which the challenge allows. As expected there are more hold buffers (8,848 repair buffers against
6,185) and a larger clock tree (about 1,900 more flip-flops); power came out higher than the 13 to
15 mW estimated, at 20.5 mW typical (vectorless).
