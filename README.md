# ProEm - Open Source Protocol Emulator

ProEm is an open-source protocol emulator ASIC: a chip that lets an RP2040 speak many serial protocols through one piece of
hardware. The RP2040 describes a frame in a few instruction bytes; the chip runs it at up to one
bit per clock, with exact timing, and sends back what it received plus a status for every frame.

Target: IHP SG13CMOS5L 130 nm through [Tiny Tapeout](https://tinytapeout.com) (8 × 4 tiles), 50 MHz.
Top module for Tiny Tapeout: `tt_um_vertrex_star_proem`.

## Contribution
|Name                        | Affiliation               | E-mail                |
|-----------------------------|---------------------------|-----------------------|
| [Paul Vincent Bezzina](https://github.com/Vertrex-star) (lead)    | University College London | zceepvb@ucl.ac.uk     |
| [Jeffery Chan](https://github.com/classikCherryWood) (co-author of the Jupyter notebook)  | University of Bristol     | qf26282@bristol.ac.uk |
| [Junzhe Chen](https://github.com/Junzhe-Chen) (advisor)           | University of Bristol     | gm25424@bristol.ac.uk |

## Video
https://github.com/user-attachments/assets/3bdbc528-d091-4936-810f-7067f472133b

## Design Choices

The design was first conceptualised in late September and turned into a working prototype, in simulation, in early October. It has not yet run on an FPGA, as I do not have access to one, so its evidence is formal proofs, simulation at the pins and tests of the routed netlist.

Many design choices at the time were made assuming that contestants would have 6x4 tiles rather than 8x4. Crucial design choices that had been a massive bottleneck have been updated to use the new chip area, notably the addition of a QSPI host link and deeper FIFO buffers to counter back pressure, particularly with the Ethernet protocol. Less crucial things have remained the same.

This architecture deviates quite significantly from the reference design provided by Jane Street, the PIO of the RP2040. The RP2040's PIO is impressive, but since communication standards are repetitive and ultimately boil down to a HEADER, MAIN and END frame, I did not think a simplified CPU architecture was the best approach. On the PIO, a protocol is a program. One instruction can do several things at once (shift a bit, set a clock pin and wait), but line coding, bit stuffing and CRCs still have to be built from instructions or left to the CPU, within the few clocks of each bit, and the four state machines of each PIO block share a 32-instruction memory. I therefore took an FSM approach to the architecture, taking advantage of the repetitive nature of communication standards. The Control Unit only decodes instructions into settings for the blocks; there is no program counter and no instruction memory. The ISA consists of only 16 instructions. The area could be optimised further, but I have left about half of the core free, to give routing and timing enough margin for the chip to work when it is manufactured.

An additional reason for this architecture is verification. The parts of a protocol that are easy to get wrong, such as line coding, bit stuffing, CRCs and timing, live in fixed blocks, and each of the chip's 19 blocks has a formal proof in SymbiYosys. For the line codec that includes the level of every bit it sends, every bit it decodes and every stuffed bit, for any data, on lines timed by the chip's own bit timer (UART, USB, CAN, Ethernet) and on lines with a clock wire (SPI and I2C, as controller and as target). A program only configures these blocks, so every protocol written for ProEm builds on that work rather than reimplementing it. On a bit-bang processor such as the RP2040's PIO, each protocol program is its own piece of software, and showing that the processor is correct says nothing about whether the program is. How the blocks join together, and whether a program's settings are right for a given protocol, are checked by tests rather than proofs, but adding a new protocol still means choosing new settings for blocks that are already verified, not writing and verifying new code.

Up to v0.7.6 the main limit on flexibility was that line codes were decoded and encoded by fixed hardware. My first attempts at an encoder and decoder that any code could be programmed into proved challenging. v0.8.0 solves it with two small tables per channel: one says which line levels each data bit is sent as, the other turns line levels back into bits. A program can load any code that fits the tables, with two line levels on one pin or up to four on a pair of pins, and a script works out the receiving table from the sending one. Voltages for three and four levels are made and read by parts outside the chip. Codes with more than four levels, more than two data wires, and large block codes such as 8b/10b are still out of reach.

I have included Claude as a contributor to this repo because of the immense help it provided in debugging, improving and formalising the RTL blocks, connecting them all together, writing the documentation and helping me create a unique ISA. [Use of AI tools](#use-of-ai-tools) lists what it did.

## 26 serial standards from one 16-instruction ISA

Every standard below runs on the same silicon; only the instruction bytes the host sends change.
Each one is tested at pin level in simulation. Those in **bold** have dedicated end-to-end tests;
the rest use the ready-made programs in [docs/standards_guide.pdf](docs/standards_guide.pdf).
JTAG was never designed in: it was added after the RTL was frozen, from existing instructions only
(see [Adding a protocol after fabrication](#adding-a-protocol-after-fabrication)).

| Area | Standards |
| --- | --- |
| Embedded and board level | **UART**, **SPI** (controller in all four modes, and target), 3-wire SPI, **I2C** (controller and target), SMBus/PMBus, SD card (SPI mode), MDIO |
| Debug ports | **SWD** (JTAG-to-SWD switch, line reset, DP reads and writes, WAIT, FAULT, parity), **JTAG** (TAP reset, IDCODE, IR and DR scans) |
| PC and consumer | **USB low speed** (receive and transmit, CRC-5/CRC-16, handshake), **PS/2**, RC5 infrared, MIDI |
| Automotive | **CAN** (bit stuffing, arbitration, CRC-15, acknowledge), CAN 2.0B / NMEA 2000, LIN, K-Line |
| Industrial | RS-232/422/485, Modbus RTU, PROFIBUS DP, SDI-12 |
| Networking and line codes | **10BASE-T** Ethernet receive and transmit (transmit from v0.7.5, quad-SPI link), **Manchester** |
| Lighting, stage and marine | DMX512, DALI, NMEA 0183 |

### Programs that describe the frame, not the pins

An RP2040's PIO, the usual way to add a protocol to a small chip, is programmed by saying how the
pins move, cycle by cycle; anything with state beyond a shift register (NRZI, bit stuffing, a CRC,
a handshake) runs in C on the CPU. A ProEm program says what the frame looks like, and the chip's
line codec, CRC unit and reply unit do the rest. For a plain UART the two are even; the gap opens
with the protocols that have that state:

| Job | RP2040 PIO (published project) | ProEm |
| --- | --- | --- |
| UART transmit | 4 instructions | 5 instructions, then 2 per byte |
| I2C register write and read | 22 instructions + 164 lines of C | 12 instructions, one program for both |
| USB low speed, packet with CRC-16 | 32 instructions (a whole PIO block) + about 1,300 lines of C | 13 instructions (39 bytes) |
| USB low speed, receive, check CRC, send ACK | as above | 12 instructions; the chip answers by itself |
| CAN frame with CRC-15 and ACK | 32 instructions + about 1,120 lines of C | 10 instructions |
| 10BASE-T receive | not implemented | 8 instructions |
| WS2812 LED strip | 4 instructions; the CPU sends one word per LED | 7 instructions, then 9 entries (18 bytes) per LED, each LED bit expanded by the host: PIO is ahead here |

What was counted, the sources, where PIO is the better tool, and four jobs side by side are in
[docs/proem_vs_pio.pdf](docs/proem_vs_pio.pdf).

![Architecture](docs/images/protocol_emulator_architecture.png)

## At a glance

| | |
| --- | --- |
| Channels | 2 independent channels, A and B, running at the same time |
| Host link | Chosen at reset by `ui[2]`: the Tiny Tapeout UART pins (UART in with auto-baud, UART out down to 4 clocks per bit), or quad SPI (v0.7.4: 4 bits in and 4 out per SCK cycle, SCK up to clk/6, about 3.9 Mbyte/s each way at 50 MHz) |
| Standards | 26, all tested at pin level (see the table above): 10 with dedicated end-to-end tests, 16 with ready-made programs |
| Buffers (v0.7.3) | Per channel: 32-entry host FIFO for write data, 64-entry frame buffer for received data (8 and 16 before) |
| Reacting on chip | `BRANCH` rules change a frame's direction, or abort it, from a field just received or from the line not reading back what the chip drove |
| CRC and reply on chip | Any CRC of 1 to 16 bits, checked on receive or appended on transmit; a fixed reply (USB ACK, CAN ACK slot) sent a set number of bits after a good or bad frame |
| Long packets | `DATA` streams while a frame runs; fixed-timing lines report an underrun if the data runs out |
| Logic | v0.7.5 layout (v0.7.6, which adds the forwarding block, passes the `gds` workflow on Tiny Tapeout's current `ttihp27a` flow; its figures are still to be added): 26,926 cells after synthesis, 36,629 after place and route (50.1 % of the 8 × 4 core area) |
| Timing | v0.7.5 layout: met after routing at all three corners on CMOS5L, 3.91 ns setup slack at 1.08 V, 125 °C (up to 62 MHz); gate-level tests 9 of 9 on the routed netlist |
| Verification | 19 blocks proven with SymbiYosys (FIFOs also at the chip's own depths; the line codec has five more, of what it sends and reads), mutation score 91.6 % (quad-SPI target: 115 of 115 behaviour-changing faults killed), Lean 4 proofs, 39 pin-level test groups run on both host links plus 10BASE-T transmit over quad SPI, gate-level tests |
| Instruction set | ISA v0.8.0 (v0.7.6 plus programmable line codes), see [docs/protocol_emulator_isa.pdf](docs/protocol_emulator_isa.pdf) |

## How it works

* **Host side.** A UART receiver with auto-baud, or (v0.7.4, chosen by a pin at reset) a quad-SPI
  target, feeds a control unit that decodes ISA instructions into registered configuration writes.
  A return path sends received data, a status per frame and link events back on a second UART, or
  on the quad-SPI link's four output lanes.
* **Input pipeline.** Every input pin passes through two synchroniser flops and one register.
* **Two channels.** Each has a host FIFO for write data, a *frame chain* (START, up to six headers,
  MAIN, END, watchdog, frame buffer, a *branch unit* with two rules, and a *CRC unit* with a
  reply pattern), an entry dispatcher, and a
  *line codec*:
  * tick source: SYNC (clock pin edge), ASYNC / RECOVER (bit timer that re-centres on edges),
    GENERATE (drives SCK / SCL, with clock stretching);
  * decoder: NRZ, NRZI, NRZI on the USB pair, Manchester, bit unstuffing;
  * encoder: the same codes, stuff insertion, I2C START / Sr / STOP, USB end of packet,
    open drain, chip select;
  * I2C target support: START / STOP detection and SDA timing against an external SCL;
  * read-back check of the driven pad, for arbitration.

The [design reference](docs/protocol_emulator_design.pdf) explains every block and gives the exact
instruction bytes for each standard. The line codec, the most involved block, has its own
walk-through: [docs/line_codec.pdf](docs/line_codec.pdf), and so does the branch unit, which lets a
frame change direction or abort itself: [docs/branch_unit.pdf](docs/branch_unit.pdf). The
[standards programming guide](docs/standards_guide.pdf) gives tested receive and transmit
programs for sixteen more standards.

## Using the chip

A host (an RP2040, or a PC through a USB-UART adapter) drives ProEm over one serial line:

1. Connect the host's TX to `ui[3]` and RX to `uo[4]`. These are the Tiny Tapeout UART pins, so on
   the demo board the RP2040 carries the link to its USB serial port with no extra wiring. The
   protocol lines are `uio[0]` to `uio[2]` for channel A and `uio[3]` to `uio[5]` for channel B.
2. After reset, send `0x55` once; the chip learns the host's baud rate from it.
3. Program a channel: line coding, clock, pin drive, and the frame's shape (START, headers,
   MAIN, END). The settings stay until they are rewritten.
4. Queue the payload with `DATA` and start with `RUN`. Fixed parts of a frame (addresses,
   commands, sync patterns) come from the program; only the payload changes per frame.
5. Read the results on `uo[4]`: received data, and one status byte per frame.

**Quad-SPI host link (v0.7.4).** Hold `ui[2]` (LINK_SEL) high while reset is released and the chip
takes the same instruction bytes four bits at a time instead: SCK on `ui[0]`, CS_n on `ui[1]`,
instructions on `ui[7:4]`, results on `uo[3:0]`, both directions at once (SPI mode 0, high nibble
first). There is no `0x55` and no `LINK`; the host sends `0x00` (NOP) when it has nothing to send,
the chip sends `0x00` between messages, and CS_n can be raised at any point without losing or
repeating a byte. At SCK = clk/6 the results come back about three times faster than on the
UART pins at their fastest (4 clocks per bit), and instructions about five times faster than
auto-baud's usual 7 clocks per bit: enough to return a full-size 10BASE-T frame. Before each `DATA` the host checks that
channel's HOST_FULL (`uo[4]` for A, `uo[5]` for B on this link). The pins reach the demo board's
RP2040 in groups its PIO can use; [host/qspi_rp2040.py](host/qspi_rp2040.py) is an example
(not yet run on a board). The ISA document gives the timing.

[host/](host/README.md) has a Python library that builds the instruction bytes and decodes the
replies on either link, and an assembler for text programs (next section). For example, sending `A0000` at 115200 baud on
channel A:

```python
import proem_host as ph
first, rest = ph.uart_tx(0, 115200, b"A0000")   # instruction bytes to send to ui[3]
```

### The assembler, and example programs

A program can also be written as text, one instruction per line, and assembled with
[host/proem_asm.py](host/proem_asm.py). This is the whole of a USB low-speed packet with its CRC
([host/examples/usb_ls_tx.pasm](host/examples/usb_ls_tx.pasm)):

```
CHANNEL B
LINE  nrzi_pair pin=3 pair_pin=4 stuff=6
CLOCK recover div=33
OUT   sending pair eop
START write 0x80 bits=8         # SYNC
HDR 1 write 0x4B bits=8         # PID DATA1
MAIN  write bits=32
CRCA  bits=16 poly=0x8005 from=main ones
CRCB  append invert
DATA  0xFF 0xFF 0x7E 0x00
RUN   write
```

```sh
python3 host/proem_asm.py host/examples/usb_ls_tx.pasm        # 13 instructions, 39 bytes, with their meaning
```

[host/examples/](host/examples/) has twelve programs: UART both ways, SPI, I2C controller and
target, USB low speed both ways, CAN, SWD, 10BASE-T receive, a WS2812 LED strip and the UART to SPI
bridge. `test/test.py` assembles eight of them, sends them to the chip and decodes the pins; the
other four are checked byte for byte against the library or the ISA document, whose programs the
pin-level suite runs. The language is described in [host/README.md](host/README.md#assembler).

### Example: answering an ARP request over 10BASE-T (v0.7.5)

A PC on the same network asks "who has 192.168.1.50?"; ProEm receives the request on one pin, the host
builds the reply, and ProEm sends it as 10BASE-T on another. This exact exchange runs in
`sim/t_ethernet_tx.cpp` and, through the Tiny Tapeout pins with these library calls, in `test/test.py`.

* **Link.** Quad SPI. A frame byte takes 40 clocks on the line and a `DATA` entry 24 on the link,
  so the host can keep ahead; on the UART pins it cannot. The host has to sustain one `DATA` every
  0.8 µs once the 32-entry FIFO has drained, so on an RP2040 the bytes go to the PIO by DMA or from
  C; the MicroPython loop in [host/qspi_rp2040.py](host/qspi_rp2040.py) is too slow for a frame.
* **Wiring.** Transmit on channel A: `uio[0]` is TD+ and its pair pin `uio[1]` is TD−, through a
  line driver and the magnetics of an RJ45 jack. Receive on `uio[6]`: RD+ and RD− through the
  magnetics into a differential receiver (an RS-422 receiver or a comparator).
* **Link pulses.** A network card shows no link without a 100 ns pulse at least every 16 ms
  between frames; `ph.eth_link_pulse()` sends one. Reload `ph.eth_tx_setup()` after it.
* **FCS.** The host computes and checks the CRC-32 (ProEm's CRC unit is at most 16 bits wide).

```python
import proem_host as ph
MY_MAC, MY_IP = [0x02, 0x50, 0x72, 0x6F, 0x45, 0x6D], [192, 168, 1, 50]

link.send(ph.eth_rx_setup(1, pin=6))     # chain B: wait for the SFD, read each frame to TP_IDL, forever
link.send(ph.eth_tx_setup(0, pin=0))     # chain A: Manchester on uio[0], complement on uio[1], 7-byte preamble
frame = read_frame(link, channel=1)      # the 8-bit entries chain B returns, up to its status byte
if ph.eth_fcs_ok(frame):
    reply = ph.arp_reply(frame, MY_MAC, MY_IP)   # None unless it is an ARP request for MY_IP
    if reply:
        first, rest = ph.eth_tx_frame(0, reply)  # MAIN + the SFD and first 19 bytes + RUN WRITE, then the rest
        link.send(first)
        link.send(rest)                          # HOST_FULL checked before each DATA
```

`eth_rx_setup` names the pin in `LINE`, `CLOCK`, `START`, `MAIN` and `END`; each has its own pin
field, and a receive program that leaves one at 0 waits on the wrong pin. The 64-byte reply is on
the line for 58 µs (72 bytes with the preamble and SFD, 40 clocks each, then TP_IDL). The transmitted signal is
described under [Status and limits](#status-and-limits); it has not yet been tried against a real
network card.

### Example: a UART to SPI bridge without the host (v0.7.6)

Setting `OUT` bit 0 (`FWD`) on a chain sends the data it receives into the other chain's host FIFO
instead of to the host. Once both chains are loaded, a bridge runs by itself; the host only sees
the statuses.

```python
import proem_host as ph
# Chain B: SPI controller, one 8-bit frame (MSB first) whenever an entry is waiting
link.send(ph.halt(1) + ph.clear(1) + ph.order(1, 1) + ph.line(1, 0, 0) + ph.clock(1, ph.GENERATE, 4, pin=1)
          + ph.out(1, 3) + ph.start(1, 0, 0, 0, 1) + ph.main(1, 8, 1) + ph.run(1))
# Chain A: UART receive at 115,200 baud on pin 2, data forwarded to chain B
link.send(ph.halt(0) + ph.clear(0) + ph.order(0, 0) + ph.line(0, 0, 2) + ph.clock(0, ph.ASYNC, 434)
          + ph.out(0, 0, fwd=1) + ph.start(0, 0x00, 1, 0, 0, pin=2) + ph.main(0, 8, 0, pin=2) + ph.run(0))
```

Entries are copied as they are, so the destination frame must take exactly what the source frame
returns (a UART to UART bridge reads and sends 9 bits, so the stop bit travels as a second entry).
Chain B's chip select goes low as soon as it is started, and stays low until the first byte has
gone out; from then on it frames each byte. There is no flow control on the line: if the destination is slower, about 64 characters are
buffered, and then frames report overflow. `t_forward` tests this bridge, the overflow case, a
UART to UART bridge and the off case on both host links; the ISA document has the details.

### Example: a line code of your own (v0.8.0)

A code is written as what the sender does: for each state and data bit, the line levels to send and the
next state. The script checks it, works out the receiving table and makes the instructions.

```python
import proem_host as ph, proem_codes as pc
WS2812 = {(0, 0): ("100", 0), (0, 1): ("110", 0)}        # a 0 is 100, a 1 is 110, always back to state 0
link.send(ph.halt(0) + ph.clear(0) + pc.setup(0, WS2812, send=True) + ph.order(0, 1) + ph.line(0, 0, 0)
          + ph.clock(0, ph.ASYNC, 20) + ph.out(0, 3) + ph.start(0, 0, 0, 0, 1) + ph.main(0, 24, 1))
link.send(ph.data(0, 8, 0x00) + ph.data(0, 8, 0xFF) + ph.data(0, 8, 0x00) + ph.run(0, 2))   # green, red, blue
```

`CLOCK`'s divider is then the length of one line level, here 400 ns. `python3 host/proem_codes.py` lists the 27
codes that come ready: Manchester in both senses, biphase mark, Miller, FM0, DShot, NEC and Sony infrared,
1-Wire writes, ISO 15693 pulse position and more. The ISA document has the limits; the main one is 5 clocks per
level on receive, so 5 Mbit/s for a code with two levels per bit.

A code can also use two pins that change together, which gives four levels, written 0 to 3 (the data pin plus
twice the pair pin). AMI, MLT-3, ARINC 429, 2B1Q, Wiegand and data-strobe come ready. 2B1Q puts two bits in
each level:

```python
B2Q = {(0, 0): ("", 1), (0, 1): ("", 2),                 # the first bit is only remembered
       (1, 0): ("0", 0), (1, 1): ("1", 0), (2, 0): ("3", 0), (2, 1): ("2", 0)}
link.send(pc.setup(0, B2Q, send=True) + ph.line(0, 0, 0, pin_b=1) + ph.out(0, 3, pair=1))
```

The pins are still digital: two resistors make the four voltages, and receiving needs comparators.

New to the toolchain? [docs/toolchain_guide.pdf](docs/toolchain_guide.pdf) explains YAML, the C++
tests, cocotb, lint, coverage, sigrok, formal proofs, the ASIC flow, timing and Tiny Tapeout from
the start. [docs/README.md](docs/README.md) lists every document.

## Adding a protocol after fabrication

A new standard is a new program, not new hardware. JTAG shows it: it was not one of the standards
the chip was designed for, and was added after the RTL was frozen, using only existing instructions:

1. **Map the signals to the blocks.** JTAG needs TCK, TMS, TDI and TDO. Chain A generates TCK on
   its clock pin and sends the TMS sequence as a write MAIN. Chain B uses TCK as its SYNC clock, so
   every bit it sends (TDI) or samples (TDO) lines up with chain A's.
2. **Write the frames.** Each scan is one chain A frame of TMS bits (to Shift-DR, n bits, back to
   Run-Test/Idle). For a write scan chain B sends the TDI bits; for a read scan it samples TDO on
   every TCK edge while holding TDI at 1, and the host picks the shift cycles out of the result.
3. **Test against a model.** `sim/t_jtag.cpp` runs a TAP model at the pins: reset, IDCODE, an IR
   scan, a 32-bit DR write and read-back, and BYPASS, at TCK from 250 kHz to 6.25 MHz.

SWD was handled the same way: the full debug-port sequence (the JTAG-to-SWD switch, line resets,
reads and writes with their turnarounds, WAIT, FAULT and parity) is a request header, two
turnaround bits, a 3-bit acknowledge with a `BRANCH` rule, and a 33-bit MAIN whose direction
follows `RUN READ` or `RUN WRITE` (`sim/t_swd.cpp`, SWCLK from 100 kHz to 6.25 MHz, with a target
model that drives SWDIO push-pull and fails the test on any turnaround clash). Both are in the
[standards guide](docs/standards_guide.pdf) and in [host/proem_host.py](host/proem_host.py).

**What does not fit**, and why:

* **JTAG scans that send arbitrary TDI and capture TDO in the same pass.** That needs three
  streams at once (TMS, TDI, TDO) and a channel pair has two. Read scans hold TDI at 1, which is
  enough for IDCODE, boundary-scan sampling and ARM's JTAG-DP (all ones selects the harmless
  RDBUFF read); writes are separate scans. A fix would be a second output stream on chain A's pair
  pin, so TMS and TDI come from one chain.
* **10BASE-T transmit needs the quad-SPI link and a fast host.** Transmit works at 50 MHz from
  v0.7.5 (see the [ARP example](#example-answering-an-arp-request-over-10base-t-v075)), but only on
  the quad-SPI link, with the host streaming one `DATA` every 0.8 µs, the FCS computed by the host,
  and link pulses sent by the host. It has been tested against models only, not a network card.
* **Frames with more than six fixed fields before the payload, or more than two decisions per
  frame.** These are limits of the block counts (six headers, two `BRANCH` rules); longer
  structures are split across frames by the host.
* **Long received frames at a fast line rate.** The return link sends two bytes per entry, so a
  10BASE-T frame longer than about 120 bytes overflows the 64-entry buffer; the overflow is always
  reported in the frame's status.

## Repository layout

```
info.yaml           Tiny Tapeout project file: title, tiles, source list, pin names
src/
  top/              tt_um_vertrex_star_proem.sv  Tiny Tapeout top level (pin map)
                    protocol_emulator.sv         chip core
                    protocol_emulator_inst.sv    instantiation template
  core/             emulator_channel, control_unit, line_codec, entry_dispatch, return_path
    frame_chain/    frame_chain and its blocks (START, headers, router, MAIN, END, watchdog,
                    branch_unit, crc_unit)
  primitives/       uart_rx, uart_tx, host_fifo, frame_buffer
  files.f           file list in compile order
  config.json       LibreLane settings used by the Tiny Tapeout GDS flow
test/               cocotb test (tb.v, test.py), runs on RTL and on the gate-level netlist
sim/                pin-level test bench (bench.h) and the tests (t_*.cpp)
  verilator/        adapter that runs the same tests on Verilator, for coverage
host/               Python host library (proem_host.py), assembler (proem_asm.py), disassembler, how to drive the chip
  examples/         twelve example programs (.pasm)
formal/             formal proofs (SymbiYosys): harnesses and .sby files
lean/               Lean 4 proofs of the reference properties, for every size
lint/               waivers.vlt, the reviewed Verilator warnings
scripts/            run.sh (all tests + synthesis), lint.sh, coverage.sh, sigrok_check.py,
                    formal.sh (all proofs), synth_ihp.sh (IHP area), sta.sh (timing estimate),
                    docs.sh (build the PDFs)
gds/                the layout (GDS, LEF), layout images and a results summary
docs/               every document as a PDF (README.md lists them), info.md (datasheet page)
  latex/            the LaTeX source of each PDF (build with scripts/docs.sh)
  images/           architecture diagram and layout picture
  diagram/          diagram generator (make_diagram.py) and its fonts (SIL OFL)
.github/workflows/  gds (Tiny Tapeout GDS, precheck, gate-level test, viewer; when the hardware changes, or by hand), test (cocotb),
                    docs (datasheet check), sim (every pin-level test, sigrok, lint), formal (every proof),
                    lean (Lean proofs)
```

Module hierarchy:

```
tt_um_vertrex_star_proem                   src/top
└── protocol_emulator                      src/top
    ├── uart_rx                            src/primitives
    ├── control_unit                       src/core
    ├── emulator_channel (A and B)         src/core
    │   ├── host_fifo                      src/primitives
    │   ├── line_codec                     src/core
    │   ├── frame_chain                    src/core/frame_chain
    │   │   ├── first_counter, header_counter (x6), start_router
    │   │   ├── main_counter, end_counter, watchdog
    │   │   ├── branch_unit, crc_unit
    │   │   └── frame_buffer               src/primitives
    │   └── entry_dispatch                 src/core
    └── return_path                        src/core
        └── uart_tx                        src/primitives
```

Every file starts with a header: file, module, type (top level, core RTL or primitive), place in
the hierarchy, submodules, author, and a description line.

## Tiny Tapeout

The chip is packaged as a Tiny Tapeout project on Tiny Tapeout's IHP template (its `main` branch, with
the `ttihp27a` actions and the CMOS5L PDK), as the Jane Street challenge asks (`info.yaml`, `src/config.json`,
top module `tt_um_vertrex_star_proem`), at 8 × 4 tiles, the size the challenge's updated rules
allow (the original brief set 6 × 4). Every push that changes the RTL or the
flow's settings runs the `gds` workflow, which builds the
layout for IHP SG13CMOS5L with LibreLane, runs the Tiny Tapeout precheck and the cocotb test on
the gate-level netlist, and publishes a 3D viewer. A green `gds` run is what the challenge
needs for a submission.

### Pin map

The host link is chosen by `ui[2]` when reset is released; everything on `uio` is the same on both.

| Pin | Direction | UART link (`ui[2]` low at reset, the default) | Quad-SPI link (`ui[2]` high at reset) | Demo board RP2040 |
| --- | --- | --- | --- | --- |
| `ui[0]` | in | unused | SCK | GPIO9 |
| `ui[1]` | in | unused | CS_n | GPIO10 |
| `ui[2]` | in | LINK_SEL, read only at reset | LINK_SEL | GPIO11 |
| `ui[3]` | in | RX: instructions (the first byte after reset must be `0x55`) | unused | GPIO12 |
| `ui[7:4]` | in | unused | IN[3:0]: instructions | GPIO20 to 17 |
| `uo[0]` | out | HOST_FULL for channel A | OUT[0] | GPIO5 |
| `uo[1]` | out | BAUD_LOCKED | OUT[1] | GPIO6 * |
| `uo[3:2]` | out | ARMED for channels B and A | OUT[3:2] | GPIO8, 7 * |
| `uo[4]` | out | TX: data and status to the host | HOST_FULL for channel A | GPIO13 |
| `uo[5]` | out | HOST_FULL for channel B | HOST_FULL for channel B | GPIO14 |
| `uo[7:6]` | out | SELECT (chip select) for channels B and A | same | GPIO16, 15 |
| `uio[0]`, `uio[1]`, `uio[2]` | in/out | pins 0 to 2, driven by channel A: data (TX, MOSI, SDA, D+), pair (D-), clock (SCK, SCL) | same | |
| `uio[3]`, `uio[4]`, `uio[5]` | in/out | pins 3 to 5, driven by channel B, same order | same | |
| `uio[7:6]` | in | pins 6 and 7 | same | |

The RP2040 column is from the demo board's pin table ([tt-demo-pcb](https://github.com/TinyTapeout/tt-demo-pcb)).
\* `uo[3:1]` are shared on the board and reach the RP2040 only while its GPIO1 is high. The quad-SPI
lanes land on consecutive GPIOs (IN on 17 to 20, OUT on 5 to 8, SCK and CS_n on 9 and 10), which is
what the RP2040's PIO needs to move a nibble in one instruction. With the input DIP switches off,
`ui[2]` is low and the chip starts on the UART link, exactly as before v0.7.4.

The `PIN` fields in the instructions count the `uio` pads, and every pad is read back, so open-drain
lines (I2C, USB) work on a single pad. A channel only drives its pads when `OUT` enables them.

### Layout

![Layout](docs/images/layout_full.png)

v0.7.6 has since passed the `gds` workflow too: on 13 and 14 December with Tiny Tapeout's earlier
actions, and again with the current `ttihp27a` ones. The figures and pictures here are still those of v0.7.5.

The GDS file, pictures of the layout and a summary of space, power and performance are in [gds/](gds/README.md).

From v0.7.2 the project uses **8 × 4 tiles** (1724.16 × 710.64 µm, set in `info.yaml`). The
current layout is v0.7.5, built by the `gds` workflow on 11 December 2026 (commit `fd85e61`) with the
Tiny Tapeout CMOS5L flow; the GDS, LEF and pictures are in [gds/](gds/README.md).

| | 8 × 4, v0.7.5 (11 December) | 8 × 4, v0.7.4 (5 December) | 8 × 4, v0.7.2 (27 November) | 6 × 4, v0.7.1 (14 October) |
| --- | --- | --- | --- | --- |
| Die | 1724.16 × 710.64 µm (1,225,260 µm²) | same | same | 1289.28 × 710.64 µm (916,214 µm²) |
| Cells after synthesis | 26,926 (the flow's count) | 26,699 | 19,417 | 18,969 (a separate count, not like for like) |
| Cells after place and route | 36,629, not counting fill | 36,242 | 26,069 | 25,612 |
| Utilisation | 50.1 % | 49.7 % | 32.4 % | 43 % |
| Setup slack at 50 MHz | 9.88 ns typical, 3.91 ns slow, 12.5 ns fast | 10.4, 4.94, 12.6 ns | 10.4, 4.76, 12.9 ns | 9.8, 3.8, 12.4 ns |
| Hold slack | 0.29 ns typical, 0.60 ns slow, 0.08 ns fast | 0.27, 0.59, 0.06 ns | 0.26, 0.59, 0.07 ns | 0.29, 0.61, 0.10 ns |
| Power at 50 MHz | 20.4 mW typical | 20.5 mW | 10.5 mW | 10.2 mW |
| Routing | 0 DRC and antenna violations, 1.42 m of wire | 0 violations, 1.39 m | 0 violations, 1.01 m | 0 violations, 1.15 m |
| Sign-off | Magic DRC 0 errors, LVS clean, gate-level tests 9 of 9 | precheck passed | gate-level tests pass | same |

The 8 × 4 die first gave the v0.7.2 logic a third more room than 6 × 4 (12 % less wire, slow-corner
margin up from 3.84 to 4.76 ns); v0.7.3 and v0.7.4 then spent some of it on deeper buffers and the
quad-SPI link without losing margin (4.94 ns). v0.7.5's layout has 3.91 ns: the worst path moved to
the branch unit's rule registers, logic v0.7.5 did not touch, because placement differs from run
to run ([gds/README.md](gds/README.md) has the detail). The slow-corner
timing work of v0.7.1 (a registered CRC input, a faster CRC update, registered FIFO and buffer
state, and setup repair after global routing in `src/config.json`) is kept, and is described in
[docs/verification_report.pdf](docs/verification_report.pdf).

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

## Use of AI tools

The challenge asks entrants to document AI use. ProEm's architecture is the authors' own, and the authors wrote the original RTL blocks. During that work, Anthropic's Claude fixed syntax errors, helped to debug and improve the blocks, wrote the module instantiations that connect them, and helped to create the instruction set. From the second verification round (November 2026) onwards, it was used for:

* the formal harnesses for the ten blocks proven in that round, the mutation-testing script, and the
  verification report that describes them;
* finding the seven issues in the verification report and proposing the v0.7.2 fixes;
* the Lean 4 proofs in `lean/`;
* the move to 8 × 4 tiles, the move of the host UART to the Tiny Tapeout UART pins, and the v0.7.3
  buffer sizes with their timing estimates;
* the v0.7.4 quad-SPI host link (`qspi_target.sv` and its wiring), its formal proof and tests, and
  the line codec sampling fix the new tests exposed;
* the SWD and JTAG programs, their tests and the host library functions for them;
* 10BASE-T transmit at 50 MHz and the ARP example (v0.7.5), and chain-to-chain forwarding (v0.7.6): the RTL changes,
  the proof and the tests;
* the proofs of what the line codec sends and reads (timed lines, SPI, I2C and target), the assembler and its example programs, and the comparison with
  the PIO;
* the programmable line codes (v0.8.0): the symbol coder, its proof and tests, and the script that makes the tables;
* the demo video, drawn by scripts from simulated pin activity and the GDS file;
* documentation: file headers, this README, and updates to the PDFs.
* Fixing syntax errors in the code and doing the tedious instantation.

Nothing it produced is accepted on its word. Every RTL change goes through the pin-level suite on both
host links and every formal proof; planted faults check that the proofs notice when a block is wrong; the Lean proofs are checked by Lean's kernel; the layout comes
only from the official Tiny Tapeout flow on GitHub; and every change was reviewed by the lead author
before it was committed.

## Running the tests

Needs Linux, macOS or WSL on Windows, with `g++`, Python 3 and Yosys:

```sh
pip install yowasp-yosys          # or install Yosys from your package manager
bash scripts/run.sh               # every test, then synthesis
SKIP_SYNTH=1 bash scripts/run.sh  # tests only
LIBERTY=path/to/sg13cmos5l_stdcell_typ_1p20V_25C.lib bash scripts/run.sh             # area in IHP cells
LIBERTY=path/to/sg13cmos5l_stdcell_slow_1p08V_125C.lib bash scripts/sta.sh           # timing
```

Every test resets the chip, sends `0x55` for auto-baud, programs it with instruction bytes on
`rx_serial`, drives or models the real protocol lines at the pins, and decodes the results from
`tx_serial`. With `PROEM_LINK=qspi` the same tests run over the quad-SPI link instead: the bench's
host model straps LINK_SEL, clocks the instructions in on IN[3:0], reads the results from
OUT[3:0], and honours HOST_FULL before each `DATA`. `run.sh` runs every test on the UART link, then
`t_qspi` and a cross-section of the suite over quad SPI; `QSPI_ALL=1 bash scripts/run.sh` reruns
all of it over quad SPI.

| Test | What it covers |
| --- | --- |
| `t_control` | auto-baud, error flags, `HALT`, `CLEAR`, `LINK`, watchdog, START alignment, 32 `DATA` entries kept and the 33rd dropped |
| `t_uart` | UART receive from a sender 2 % off rate, transmit on the other channel; a start edge at every phase of the receiver's bit timer (v0.7.4) |
| `t_spi` | SPI controller full duplex against a slave model; SPI target against a master model |
| `t_i2c` | I2C controller on an open-drain bus: write, read with repeated START, clock stretching, NACK |
| `t_ps2` | PS/2 device to host |
| `t_ethernet` | 10BASE-T receive from a jittered Manchester line, CRC checked; a 64-byte frame returned whole; a 300-byte frame's overflow reported (returned whole over quad SPI) |
| `t_manchester` | Manchester transmit decoded by the other channel |
| `t_usb` | USB low speed receive (stuffing, SE1 and stuff errors), transmit, and loopback |
| `t_random` | 1,800 random programs in both bit orders |
| `t_i2c_target` | I2C target at 0x42: write, read (branch on R/W), wrong address, repeated START; SCL 417 kHz and 1 MHz |
| `t_branch` | acknowledge handling (OK continues, WAIT and FAULT abort); CAN-style arbitration won and lost |
| `t_stream` | underrun abort; 12-byte UART and 20-byte SPI frames fed while running |
| `t_random_branch` | 600 random branch programs: capture-any header, random rules, actions and run modes |
| `t_standards` | 16 more standards, receive and transmit (42 checks), including RC5 infrared and the v0.7 features: RS-232/422/485 with driver enable, MIDI, NMEA 0183, PROFIBUS DP, Modbus RTU, DMX512, LIN master and slave, K-Line fast init, SDI-12, SMBus with PEC, MDIO, SD card CMD0/CMD8 with CRC-7, 3-wire SPI, DALI, CAN 2.0B extended (NMEA 2000) |
| `t_modes` | SPI controller in all four modes against a device that needs hold time; both BRANCH rules; NOP |
| `t_crc` | USB CRC-16 receive with ACK reply, CRC-5 tokens, USB transmit with CRC appended; CAN with stuffing, CRC-15 and ACK slot from a node model and chip to chip; 60 random CRCs looped chip to chip |
| `t_swd` | full SWD host against an ADIv5 debug-port model: JTAG-to-SWD switch, line reset, DPIDR, ABORT, CTRL/STAT power-up handshake, WAIT, FAULT, bad write parity, no response before DPIDR, no turnaround clash; SWCLK 100 kHz to 6.25 MHz |
| `t_jtag` | JTAG host on both chains against an IEEE 1149.1 TAP model: reset, IDCODE, IR scan, 32-bit DR write and read-back, BYPASS; TCK 250 kHz to 6.25 MHz |
| `t_qspi` | Quad-SPI host link (v0.7.4): LINK_SEL strap, idle link reads only `0x00`, 10BASE-T frames up to 1,518 bytes returned whole, CS_n raised part-way through bytes at random with SCK jitter, HOST_FULL flow control streaming 64 bytes through the 32-entry FIFO; SCK at clk/6, /8, /16 and /40 |
| `t_ethernet_tx` | 10BASE-T transmit at 50 MHz over quad SPI (v0.7.5): frames of 64 to 1,518 bytes read back by the other chain and by a software receiver at 0 and ±100 ppm, bit and edge timing (jitter at 8.0 and 8.5 bit times), the complement on the pair pin, TP_IDL, a link pulse between frames, and an ARP request on `uio[6]` answered with a reply built by the host |
| `t_ws2812` | WS2812 LED strips: each LED bit sent as three 400 ns NRZ bits (100 or 110), decoded by pulse width with every high and low time checked against the datasheet; 1 and 3 LEDs on either link, 60 LEDs streamed over quad SPI; the line latches low |
| `t_forward` | Chain-to-chain forwarding (v0.7.6): UART in, SPI out with no host relaying and host bytes mixed in; a fast UART into a slow SPI (in-order delivery, overflow reported once the buffers fill); UART to UART at twice the rate; forwarding off; both host links and both directions |
| `t_symbol` | Programmable line codes (v0.8.0): 19 one-pin and 8 two-pin codes sent, compared level by level, read back, and read from a sender 1.5 % fast or slow; 100 random codes; 2B1Q decoded from the voltages two resistors would make; a WS2812 strip that measures pulses, a NEC remote's whole frame, a MIL-STD-1553 word; code errors, HALT, underrun and lost arbitration inside a symbol; CRC over a coded line; CLEAR; at 5, 8 and 40 clocks per level |

## Formal proofs

Every one of the chip's nineteen RTL blocks is proven with [SymbiYosys](https://github.com/YosysHQ/sby),
for every possible input sequence and with no depth limit: the host FIFO, frame buffer, UART
receiver and transmitter, quad-SPI target (v0.7.4), control unit (against a second decoder written from the ISA), return
path, entry dispatcher, branch unit, CRC unit, line codec, start router, START, header, MAIN and
END counters, the watchdog, and (v0.7.6) the forwarding block, in front of a real host FIFO, and (v0.8.0) the symbol coder, for every possible table. Each harness wraps the unchanged RTL with a small reference model,
mostly written from the ISA rather than the RTL; each proof also has a cover task showing its
interesting cases are reachable, and mutation testing (`scripts/mutate.py`) checks that planted
faults make the proofs fail. With the
[OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) installed:

```sh
bash scripts/formal.sh                # every prove and cover task, the FIFOs also at depth 8 and at the chip's depths
FORMAL_DEEP=1 bash scripts/formal.sh  # adds the wider uart_rx ratios and the return_path line check
```

The line codec has six proofs. One counts entries in and out; `line_codec_data` follows the
data: every clock of every bit on the pads (NRZ, NRZI, USB pair, Manchester), stuff bits, and the end
of packet, and in the other direction every decoded bit, dropped stuff bit and stuff error for any
waveform. Its reference is the standards' own rule, that the bit after N equal bits is a stuff bit,
rather than the codec's run counter. Three more cover the lines with a clock wire, from the other
device's side: a device that samples on the SPI mode's edge gets the queued bits in order
(`line_codec_spi`, all four modes); on a modelled I2C bus with any amount of clock stretching, SDA moves
while SCL is high only to make the START, repeated START and STOP that were asked for
(`line_codec_i2c`); and the same as a target, on someone else's clock (`line_codec_target`). The
last (`line_codec_two`, v0.8.0) shows that the second pin of a two-pin line does exactly what the first would.
`python3 scripts/codec_faults.py` plants 66 faults in the codec, two of them real bugs fixed in v0.7.5,
and 41 in the symbol coder and the second pin; the proofs catch all 107.

[formal/README.md](formal/README.md) lists what each proof covers, and
[docs/verification_report.pdf](docs/verification_report.pdf) explains the method, the assumptions
each proof relies on, the mutation scores and how far each proof can be trusted.

The [lean/](lean/README.md) folder adds machine-checked Lean 4 proofs of four reference properties
for every size, not only the chip's: the CRC detects every single-bit error, the return path's
round robin is fair, MAIN's entries decode back to exactly the bits on the line, and the start
router runs one block at a time (`cd lean && lake build`).

## Other checks

```sh
bash scripts/lint.sh                  # Verilator -Wall, reviewed waivers in lint/waivers.vlt
bash scripts/coverage.sh              # every pin-level test on Verilator, line coverage in build/cov
python3 scripts/sigrok_check.py       # standards waveforms decoded by sigrok-cli's protocol decoders
PDK_ROOT=path/to/IHP-Open-PDK bash scripts/synth_ihp.sh typ_1p20V_25C   # area and logic depth in CMOS5L cells
```

[docs/verification_report.pdf](docs/verification_report.pdf) gives the results, the seven findings of
the second verification round and how each was resolved.

## Regenerating the diagram and the PDFs

```sh
pip install playwright && python -m playwright install chromium
python docs/diagram/make_diagram.py      # writes docs/images/protocol_emulator_architecture.png
bash scripts/docs.sh                     # rebuilds every PDF in docs/ (needs pdflatex)
```

## Status and limits

All tests, on both host links, every formal proof and the cocotb suite (13 of 13) pass on
v0.8.0, which has not been through the `gds` workflow yet. v0.7.5 places, routes and meets timing at every corner on 8 × 4 Tiny Tapeout tiles on the
CMOS5L template, with DRC and LVS clean and the cocotb suite passing on the routed netlist. v0.7.6,
which adds the forwarding block, passed the `gds` workflow (layout, precheck and gate-level test) on 13
and 14 December. Known limits
are listed in [Adding a protocol after fabrication](#adding-a-protocol-after-fabrication) and the
design reference; the main ones are the return link bandwidth on the UART pins (10BASE-T frames
longer than about 120 bytes overflow, and say so; the quad-SPI link returns them whole), 10BASE-T transmit only over quad SPI and not yet tried on a network card, forwarding bridges with no flow control on the line (a fast source loses characters once about 64 are buffered), JTAG scans that need
TDI and TDO in the same pass, and the instruction link rate when feeding fast fixed-timing lines. Every block has a formal proof. What the proofs do
not cover is how the blocks join (the frame chain, the channel and the chip core), the line codec with
a cancel part-way through a bit, and MAIN's acknowledge and wait-for-END modes; those are covered by
simulation and sigrok (see the verification report). Still to
do: a test on real hardware (including the quad-SPI link from the RP2040).

**The 10BASE-T transmit signal (v0.7.5).** A 10 Mb/s bit is 5 clocks at 50 MHz, so each bit's first
half is 2 clocks (40 ns) and its second half 3 (60 ns); every bit boundary is on time. Measured on
the transmitted frames in `t_ethernet_tx`: edges a whole number of bit times apart are exact, and
edges 8.5 bit times apart are within ±10 ns. A transmitter conformance test allows ±11 ns through
the twisted-pair model and ±20 ns into 100 Ω, and a receiver must accept ±13.5 ns (UNH-IOL
10BASE-T MAU test suite, tests 14.1.10, 14.1.11 and 14.2.2, citing IEEE 802.3 14.3.1.2.3 and
14.3.1.3.1). That leaves 1 ns of the ±11 ns for the line driver and the cable. Alternating the
split (2 then 3 clocks, then 3 then 2) was tried on paper and rejected: it makes edges 8.0 bit times
apart ±20 ns off. After the last bit the line goes high at the end of the bit cell and stays high
for TP_IDL, 320 ns after a final 0 and 380 ns after a final 1 (802.3: 250 to 450 ns). A software
receiver whose clock is 100 ppm off either way decodes every frame, and ProEm's own receiver on
the other chain reads them back. Whenever both are driven, the pair pin carries the complement of the data pin.

## Licence

Apache-2.0, see [LICENSE](LICENSE).

Paul Vincent Bezzina
