# Using ProEm

The pin map, driving the chip from a host, worked examples, and adding a protocol of your own. Back to the [README](../../README.md).

## Pin map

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

## Driving the chip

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
RP2040 in groups its PIO can use; [host/qspi_rp2040.py](../host/qspi_rp2040.py) is an example
(not yet run on a board). The ISA document gives the timing.

[host/](../host/README.md) has a Python library that builds the instruction bytes and decodes the
replies on either link, and an assembler for text programs (next section). For example, sending `A0000` at 115200 baud on
channel A:

```python
import proem_host as ph
first, rest = ph.uart_tx(0, 115200, b"A0000")   # instruction bytes to send to ui[3]
```

### The assembler, and example programs

A program can also be written as text, one instruction per line, and assembled with
[host/proem_asm.py](../host/proem_asm.py). This is the whole of a USB low-speed packet with its CRC
([host/examples/usb_ls_tx.pasm](../host/examples/usb_ls_tx.pasm)):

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

[host/examples/](../host/examples/) has twelve programs: UART both ways, SPI, I2C controller and
target, USB low speed both ways, CAN, SWD, 10BASE-T receive, a WS2812 LED strip and the UART to SPI
bridge. `test/test.py` assembles eight of them, sends them to the chip and decodes the pins; the
other four are checked byte for byte against the library or the ISA document, whose programs the
pin-level suite runs. The language is described in [host/README.md](../host/README.md#assembler).

### Example: answering an ARP request over 10BASE-T (v0.7.5)

A PC on the same network asks "who has 192.168.1.50?"; ProEm receives the request on one pin, the host
builds the reply, and ProEm sends it as 10BASE-T on another. This exact exchange runs in
`sim/t_ethernet_tx.cpp` and, through the Tiny Tapeout pins with these library calls, in `test/test.py`.

* **Link.** Quad SPI. A frame byte takes 40 clocks on the line and a `DATA` entry 24 on the link,
  so the host can keep ahead; on the UART pins it cannot. The host has to sustain one `DATA` every
  0.8 µs once the 32-entry FIFO has drained, so on an RP2040 the bytes go to the PIO by DMA or from
  C; the MicroPython loop in [host/qspi_rp2040.py](../host/qspi_rp2040.py) is too slow for a frame.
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
described under [The 10BASE-T transmit signal](#the-10base-t-transmit-signal); it has not yet been tried against a real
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

New to the toolchain? [docs/toolchain_guide.pdf](toolchain_guide.pdf) explains YAML, the C++
tests, cocotb, lint, coverage, sigrok, formal proofs, the ASIC flow, timing and Tiny Tapeout from
the start. [docs/README.md](README.md) lists every document.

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
[standards guide](standards_guide.pdf) and in [host/proem_host.py](../host/proem_host.py).

**Full JTAG scans (v0.8.0).** The scans above either write or read. Sending any TDI while capturing TDO needs TMS and
TDI from one chain, and the two-pin line codes give exactly that: chain A sends TMS on its data pin and TDI on its
pair pin, one bit of each per TCK, and chain B reads TDO. The code is six `SYMTX` rows that turn each pair of data
bits into one level of two pins. `sim/t_jtag.cpp` exchanges random 32-bit words this way, written and read in one pass.

**What does not fit**, and why:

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

## The 10BASE-T transmit signal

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
