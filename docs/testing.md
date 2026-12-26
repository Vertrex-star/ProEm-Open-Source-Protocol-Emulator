# Testing ProEm

How to run every test and proof, and what each covers. Back to the [README](../../README.md).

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
| `t_jtag` | JTAG host on both chains against an IEEE 1149.1 TAP model: reset, IDCODE, IR scan, 32-bit DR write and read-back, BYPASS; full scans that write and read random words in one pass (v0.8.0); TCK 250 kHz to 6.25 MHz |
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

[formal/README.md](../formal/README.md) lists what each proof covers, and
[docs/verification_report.pdf](verification_report.pdf) explains the method, the assumptions
each proof relies on, the mutation scores and how far each proof can be trusted.

The [lean/](../lean/README.md) folder adds machine-checked Lean 4 proofs of four reference properties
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

[docs/verification_report.pdf](verification_report.pdf) gives the results, the seven findings of
the second verification round and how each was resolved.

## Regenerating the diagram and the PDFs

```sh
pip install playwright && python -m playwright install chromium
python docs/diagram/make_diagram.py      # writes docs/images/protocol_emulator_architecture.png
bash scripts/docs.sh                     # rebuilds every PDF in docs/ (needs pdflatex)
```
