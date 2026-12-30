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
https://github.com/user-attachments/assets/a5079c9c-3733-41fc-8ee4-63e5abc7c4f2

## IEEE SSCS Code-a-Chip, ISSCC 2027

ProEm was also submitted to the IEEE Solid-State Circuits Society's Code-a-Chip competition for ISSCC 2027, as a [Jupyter notebook](notebook/ProEm_Code_a_Chip.ipynb) that runs in the browser ([open in Colab](https://colab.research.google.com/github/Vertrex-star/ProEm-Open-Source-Protocol-Emulator/blob/main/notebook/ProEm_Code_a_Chip.ipynb)). The competition is more academic than the Jane Street challenge, so Jeffery Chan and Junzhe Chen joined to help write the notebook for that audience. It starts from a question rather than from the hardware: can you trust your tester?

It was not selected for an award, but tied 13th out of 59 submissions, with full marks for documentation:

| Category | Average of three reviewers |
| --- | --- |
| Novelty | 3.00 / 4 |
| Documentation | 4.00 / 4 |
| Framework | 3.67 / 4 |
| **Total** | **10.67 / 12** |

The reviewers liked the compact instruction set, the formal and cocotb verification, the randomised UART tests and the interactive playground. Their one criticism was that the application is niche.

## Design Choices

The design was first conceptualised in late September and turned into a working prototype, in simulation, in early October. It has not yet run on an FPGA, as I do not have access to one.

Many design choices at the time were made assuming that contestants would have 6x4 tiles rather than 8x4. Crucial design choices that had been a massive bottleneck have been updated to use the new chip area, notably the addition of a QSPI host link and deeper FIFO buffers to counter back pressure, particularly with the Ethernet protocol. Less crucial things have remained the same.

This architecture deviates quite significantly from the reference design provided by Jane Street, the PIO of the RP2040. The RP2040's PIO is impressive, but since communication standards are repetitive and ultimately boil down to a HEADER, MAIN and END frame, I did not think a simplified CPU architecture was the best approach. I therefore took an FSM approach to the architecture, taking advantage of the repetitive nature of communication standards. The Control Unit only decodes instructions into settings for the blocks; there is no program counter and no instruction memory. The ISA consists of only 16 instructions. The area could be optimised further, but I have left about 30 % of the core free, to give routing and timing enough margin.

An additional reason for this architecture is verification. The parts of a protocol that are easy to get wrong, such as line coding, bit stuffing, CRCs and timing, live in fixed blocks, and each block has its own formal proof. Adding a new protocol means choosing new settings for blocks that are already verified, rather than writing and verifying new code. How the blocks join together, and whether the settings are right for a given protocol, are checked by tests rather than proofs.

The main limit on flexibility used to be that line codes were encoded and decoded by fixed hardware. My first attempts at an encoder and decoder that any code could be programmed into proved challenging. v0.8.0 solves this for most simple line codes with two small tables per channel: one says which line levels each data bit is sent as, the other turns line levels back into bits. Larger codes, such as 8b/10b, are still out of reach.

I have included Claude as a contributor to this repo because of the immense help it provided in debugging, improving and formalising the RTL blocks, connecting them all together, writing the documentation and helping me create a unique ISA. [Use of AI tools](#use-of-ai-tools) lists what it did.

![Architecture](docs/images/protocol_emulator_architecture.png)

## Surprises

**An LED strip is a frame too.** My assumption that every communication standard boils down to a HEADER, MAIN and END does have a few exceptions, so I decided to test one that did not fit it: the WS2812 LED strip. It has no start bit, address or header, and it hides each bit in the width of a pulse, so I did not expect it to work on an architecture built around frames. Yet it worked in simulation without changing any RTL, because underneath it is still a run of bits followed by a pause. It showed me that the frame idea reaches further than the serial standards I had in mind.

**JTAG gained a missing feature by accident.** It was first added after the RTL was frozen, but only as separate read and write scans, and this README used to say that doing both in one pass would need a hardware change. The line-code tables turned out to be that change. They were built for multi-level codes such as 2B1Q, yet the same feature sends TMS and TDI from one channel while the other reads TDO.

**Four levels cost no extra table rows.** A second pin was expected to need bigger tables. Reading the same rows differently, as fewer states with more levels, was enough.

**Avoiding a processor led back to a small piece of one.** Each line-code table is a state register that picks a row, and a row that gives an output and the next state. That is close to microcode, the way many classical CPU architectures were controlled inside.

## 26 serial standards from one 16-instruction ISA

Every standard below runs on the same silicon; only the instruction bytes the host sends change.
Each one is tested at pin level in simulation. Those in **bold** have dedicated end-to-end tests;
the rest use the ready-made programs in [docs/standards_guide.pdf](docs/standards_guide.pdf).
JTAG was never designed in: it was added after the RTL was frozen, from existing instructions only
(see [how](docs/using_the_chip.md#adding-a-protocol-after-fabrication)).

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

## At a glance

| | |
| --- | --- |
| Channels | 2, running at the same time; one can feed the other without the host |
| Host link | UART or quad SPI, chosen by a pin at reset |
| On chip | Bit timing, line codes, bit stuffing, CRCs up to 16 bits, header matching, automatic replies, clock stretching, timeouts |
| Buffers | Per channel: 32-entry host FIFO, 64-entry frame buffer |
| Layout | 8 × 4 tiles, 69.2 % of the core used, 23.7 mW at 50 MHz ([gds/](gds/README.md)) |
| Timing | Met at all three corners, with 7.72 ns to spare at the slow one |
| Verification | Every block formally proven, 107 of 107 planted faults caught in the line codec and code tables, pin-level tests on both host links, 13 of 13 tests on the routed netlist |

![Layout](docs/images/layout_full.png)

## Try it

A program is a text file that describes the frame. This is a whole USB low-speed packet with its CRC:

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
python3 host/proem_asm.py host/examples/usb_ls_tx.pasm   # the instruction bytes, with their meaning
python3 host/proem_codes.py                              # the line codes that come ready
```

Edit any program in [host/examples/](host/examples/), or start from
[ws2812_symbols.pasm](host/examples/ws2812_symbols.pasm) for a line code of your own.
[docs/using_the_chip.md](docs/using_the_chip.md) has the pin map, the Python library and worked examples: an ARP reply
over 10BASE-T, a UART to SPI bridge without the host, and adding a new protocol.

## Running the tests

Needs Linux, macOS or WSL on Windows, with `g++`, Python 3 and Yosys:

```sh
pip install yowasp-yosys
SKIP_SYNTH=1 bash scripts/run.sh      # every pin-level test
bash scripts/formal.sh                # every proof (needs the OSS CAD Suite)
python3 scripts/codec_faults.py       # planted faults that the proofs must catch
cd test && make                       # cocotb, on the Tiny Tapeout pins
```

[docs/testing.md](docs/testing.md) says what each test and proof covers, and lists the other checks.

## Documents

| | |
| --- | --- |
| [Instruction set](docs/protocol_emulator_isa.pdf) | Every instruction, bit by bit, including the programmable line codes |
| [Design reference](docs/protocol_emulator_design.pdf) | Every block, with the instruction bytes for each standard |
| [Standards guide](docs/standards_guide.pdf) | Tested programs for sixteen more standards |
| [Verification report](docs/verification_report.pdf) | The method, the results, and what is not covered |
| [Using the chip](docs/using_the_chip.md), [testing](docs/testing.md), [repository layout](docs/repository.md) | Practical guides |
| [ProEm and the PIO](docs/proem_vs_pio.pdf) | What was counted, and where the PIO is better |

[docs/README.md](docs/README.md) lists the rest.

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

Nothing it produced is accepted on its word. Every RTL change goes through the pin-level suite on both
host links and every formal proof; planted faults check that the proofs notice when a block is wrong; the Lean proofs are checked by Lean's kernel; the layout comes
only from the official Tiny Tapeout flow on GitHub; and every change was reviewed by the lead author
before it was committed.

## Status and limits

Every test, every formal proof and the `gds` flow's layout checks pass on v0.8.0. It has not run on real hardware.

* **Not proven:** how the blocks join. That is covered by simulation.
* **Does not fit:** frames with more than six header fields or two decisions, more than four line levels, more than two
  data wires, and large block codes such as 8b/10b. The host has to split or handle these.
* **10BASE-T transmit** needs the quad-SPI link and a fast host, and has not been tried on a network card.
* **Bridging** has no flow control: a fast source loses data once about 64 characters are buffered, and says so.
* **Three- and four-level voltages** are made and read by parts outside the chip, and have only been modelled.

## Licence

Apache-2.0, see [LICENSE](LICENSE).

Paul Vincent Bezzina
