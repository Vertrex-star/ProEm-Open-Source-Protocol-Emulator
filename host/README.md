# Using ProEm from a host

ProEm does nothing on its own. A host (an RP2040, or a PC through a USB-UART adapter) programs it
over a serial line (or, from v0.7.4, a quad-SPI link), and the chip then produces or receives the protocol at the pins with exact
timing. `proem_host.py` builds the instruction bytes and decodes the replies.

## Wiring: UART link (the default)

| Chip pin | Connect to |
| --- | --- |
| `ui[3]` (RX) | Host UART TX: instructions to the chip |
| `uo[4]` (TX) | Host UART RX: results from the chip |
| `uio[0]`, `uio[1]`, `uio[2]` | Channel A: data (TX, MOSI, SDA, D+), pair (D-), clock (SCK, SCL) |
| `uio[3]`, `uio[4]`, `uio[5]` | Channel B, same order |
| `uo[0]`, `uo[5]` | HOST_FULL for A and B: pause sending DATA while high |
| `clk`, `rst_n` | 50 MHz clock and reset (from the Tiny Tapeout demo board) |

`ui[3]` and `uo[4]` are the Tiny Tapeout UART pins: on the demo board the RP2040 connects them to
its USB serial port, so a PC can talk to the chip over the board's USB cable with no extra wiring.

The pins are logic level. USB, CAN, RS-485 and Ethernet need the usual transceiver or line driver.

## Wiring: quad-SPI link (v0.7.4)

Hold `ui[2]` (LINK_SEL) high while `rst_n` rises and for 4 clocks after; with it low the chip uses
the UART link above, unchanged.

| Chip pin | Use | Demo board RP2040 |
| --- | --- | --- |
| `ui[0]` | SCK from the host | GPIO9 |
| `ui[1]` | CS_n from the host | GPIO10 |
| `ui[2]` | LINK_SEL (high at reset) | GPIO11 |
| `ui[7:4]` | IN[3:0]: instructions, IN[0] on `ui[4]` | GPIO17 to 20 |
| `uo[3:0]` | OUT[3:0]: results, OUT[0] on `uo[0]` | GPIO5 to 8 (6 to 8 only while GPIO1 is high) |
| `uo[4]`, `uo[5]` | HOST_FULL for A and B | GPIO13, 14 |

SPI mode 0: SCK idles low; on each rising edge one nibble crosses each way, high nibble first, so
every two SCK cycles carry a byte in and a byte out. Each SCK level must last at least 3 chip clocks
(SCK up to 8.3 MHz at 50 MHz), CS_n must be low 5 clocks before the first rising edge and high
5 clocks between transactions, and the host changes IN[3:0] only after a rising edge (on the
falling edge). The full timing table is in the ISA document.

* **Idle and polling.** Send `0x00` (NOP) when there is nothing to send; the chip sends `0x00`
  between messages, so poll with `0x00` to collect results. `QspiReturn` skips the fill.
* **Cut short.** Raise CS_n whenever you like: a half-sent byte is dropped by the chip and a
  half-read one is sent again, so drop your own half byte and resend your half-sent one.
* **Flow control.** Before each `DATA` instruction wait while its channel's HOST_FULL is high,
  read at least 5 chip clocks after the SCK rising edge that ended the previous instruction.
  `split_instructions()` splits a program at instruction boundaries for this.

[qspi_rp2040.py](qspi_rp2040.py) is a MicroPython example for the demo board's RP2040: a 3-instruction
PIO program clocks one nibble each way per SCK cycle on the GPIO groups above. It has **not been run
on a board yet**; the link itself is proven (`formal/qspi_target.sby`) and tested in simulation
(`sim/t_qspi.cpp`, and every other test with `PROEM_LINK=qspi`) and in cocotb on the Tiny Tapeout
pins (`test_qspi_link`, `test_qspi_cut_short`, which decode with this library's `QspiReturn`).

## The sequence

1. **Reset**, then send `0x55` once. The chip measures it to learn the host's baud rate
   (auto-baud), so any common rate works. (Quad-SPI link: no sync byte; start programming.)
2. **Program a channel.** Instructions set the line coding, the clock, how the pins are driven,
   and the shape of a frame (START, up to six headers, MAIN, END). These settings stay until they
   are rewritten, `CLEAR` is sent, or the chip is reset.
3. **Queue payload** with `DATA` (1 to 8 bits per entry; the host FIFO holds 32 entries per channel, 8 before v0.7.3).
4. **Start** with `RUN`. Plain `RUN` also starts a new frame whenever payload is waiting, which is
   what a transmit stream needs; `RUN READ` and `RUN WRITE` run one transaction each.
5. **Read the replies** on `uo[4]` (quad SPI: on OUT[3:0], skipping `0x00` between messages): every
   message is two bytes.

| First byte | Second byte | Meaning |
| --- | --- | --- |
| `0x80 + L` (A) or `0xA0 + L` (B), L = 0 to 8 | value | Data received: L bits |
| `0x8E` (A) or `0xAE` (B) | result | CRC result of a read frame, before its status: bit 0 good, bit 1 checked |
| `0x8F` (A) or `0xAF` (B) | flags | End of a frame: bit 0 complete, 1 abort, 2 timeout, 3 line error, 4 overflow, 5 underrun, 6 branch matched, 7 branch abort |
| `0xC0` | flags | Link events: bit 0 receive error, 1 bad instruction, 2 DATA dropped on A, 3 on B |

`decode_return()` turns a stream of these bytes into a list of events; on the quad-SPI link use a
`QspiReturn` object, whose `feed()` gives the same events and skips the `0x00` fill.

The full instruction set is in [docs/protocol_emulator_isa.pdf](../docs/protocol_emulator_isa.pdf),
with the exact bytes for every protocol in its examples.

## Example: send a UART message

```python
import serial
import proem_host as ph

s = serial.Serial("COM5", 115200, timeout=1)
s.write(bytes([0x55]))                          # once after reset
first, rest = ph.uart_tx(0, 115200, b"A0000")   # channel A, 115200 baud
s.write(bytes(first))                           # setup + first 4 bytes + RUN
s.write(bytes(rest))                            # the rest, streamed while it runs
print(ph.decode_return(s.read(10)))             # five ('status', 0, 1): each byte sent
```

`uart_tx` programs one frame per character: START writes the start bit, MAIN writes 9 bits
(8 data bits LSB first, then the stop bit) taken from two `DATA` entries. For `b"A0000"` it sends:

```
90 60                  CLEAR channel A, ORDER LSB first
A0 00 00               LINE: plain coding
B0 40 00 01 B2         CLOCK: timed, 434 clocks per bit (115200 baud at 50 MHz)
D0 E0                  OUT: push-pull, idle high
10 81 00 00            START: write 1 bit = 0
30 40 00 09            MAIN: write 9 bits
C7 41 C0 01            'A' and its stop bit
C7 30 C0 01 (x3)       '0' and its stop bit
70                     RUN
C7 30 C0 01            the last '0', streamed
```

For channel B use `ch=1`; the data goes out on `uio[3]`. The cocotb test
`test_send_uart_A0000` in `test/test.py` runs exactly this and checks the pin with a UART
receiver model.

## Assembler

[proem_asm.py](proem_asm.py) turns a text program into instruction bytes. One line is one instruction, in
order; nothing is added. [examples/](examples/) has twelve programs.

```sh
python3 proem_asm.py examples/can_tx.pasm             # each instruction: its bytes and what they mean
python3 proem_asm.py examples/can_tx.pasm --hex       # just the bytes
python3 proem_asm.py examples/can_tx.pasm -o can.bin  # to a file, ready to send
```

```python
import proem_asm
s.write(bytes(proem_asm.assemble_file("examples/can_tx.pasm")))
```

`CHANNEL A` or `CHANNEL B` names the channel for the lines after it. `#` starts a comment. Numbers can be
`12`, `0x0C` or `0b1100`. A word it does not know, a missing field or a value out of range stops it with the
file and line. Fields in brackets are optional.

| Line | Fields |
| --- | --- |
| `ORDER` | `lsb` or `msb` |
| `LINE` | `nrz`, `nrzi`, `nrzi_pair`, `manchester` or `thomas`; `pin=` [`pair_pin=`] [`stuff=`] [`any`: stuff after equal bits, not ones] [`invert`] [`boundary`] |
| `CLOCK` | `async`, `recover` or `generate` with `rate=` (Hz) or `div=`, or `sync`; [`pin=`] [`edge=rising`, `falling`, `both`] [`idle_high`] [`end_tick=bit`, `clock`, `middle`] |
| `OUT` | `off`, `sending`, `open_drain` or `always`; [`idle_high`] [`pair`] [`eop`] [`i2c`] [`select_high`] [`forward`] |
| `START` | `read` or `write`, value, `bits=` (0: no value) [`pin=`] [`capture`] |
| `HDR n` | `read` or `write`, value or `any`, `bits=` [`on_read` or `on_write`] [`capture`] [`restart`] [`seek`] |
| `MAIN` | `read`, `write` or `follow`; `bits=` or `until_end` [`pin=`] [`ack`] [`restart`] |
| `END` | pattern, `bits=` `pin=` [`pair_pin=`] [`invert`] [`error`: both lines high aborts] |
| `BRANCH n` | `start` or `hdr1` to `hdr6` with `value=` [`mask=`], or `mismatch`, `crc`, `off`; `hit=` [`miss=`] `keep`, `read`, `write`, `abort` |
| `CRCA`, `CRCB` | `bits=` `poly=` [`from=start`, `hdr1`..., `main`] [`ones`]; then `check`, `append` [`invert`] [`residue=`] [`bytes`] [`span`], or `off` |
| `REPLY` | `good`, `bad` or `always`, pattern, `bits=` [`gap=`]; or `off` |
| `DATA` | bytes, `value:bits` for shorter entries, `"text"`; several on a line |
| `RUN`, `WDOG`, `LINK` | [`read` or `write`]; a limit in clocks; `rate=` or `div=` |
| `HALT`, `CLEAR`, `NOP` | none |

`PIN` fields count the `uio` pads. Channel A drives data on 0, pair on 1 and clock on 2; channel B on 3, 4 and 5.
`python3 test_asm.py` checks the assembler and the examples without a simulator.

## Other protocols

The same pattern covers every standard: fixed parts of a frame (addresses, commands, sync
patterns) go in START and the headers, the payload goes through `DATA`, and the ending comes from
`OUT` (I2C STOP, USB end of packet, chip select).
The ISA document lists complete programs for SPI, I2C (controller and target), USB low speed,
10BASE-T receive, PS/2, SWD, JTAG and CAN-style arbitration.
[docs/standards_guide.pdf](../docs/standards_guide.pdf) gives tested programs for sixteen more
standards, from RS-485 and Modbus RTU to DALI, CAN 2.0B and RC5 infrared, and for SWD and JTAG.

## SWD and JTAG

`swd_setup()`, `swd_switch_frames()`, `swd_transaction_config()`, `swd_read()` and `swd_write()`
build a full SWD host on channel A (SWDIO on `uio[0]`, SWCLK on `uio[2]`). `jtag_setup()`,
`jtag_tms()`, `jtag_tdi_sender()` and `jtag_tdo_reader()` build a JTAG host on both channels (TMS
`uio[0]`, TCK `uio[2]`, TDI `uio[3]`, TDO `uio[6]`), with `jtag_reset()`, `jtag_dr_tms()` and
`jtag_ir_tms()` for the TMS sequences. Send each frame, then wait for its status and for
`SELECT_A` (`uo[6]`) to go inactive before reconfiguring the channel. The exact sequences, and why
the SWD acknowledge is read after two turnaround bits, are in the standards guide; `sim/t_swd.cpp`
and `sim/t_jtag.cpp` run them against target models.

## CRC and reply

The chip can check or append a CRC itself and answer a good frame with a short reply. Three
builders set this up; `crc_wire()` computes the same CRC in Python, bit by bit in wire order, for
checking results or building test data.

```python
# USB low speed, channel A: check the DATA packet's CRC-16 and send an ACK handshake
prog  = ph.crc_a(0, 16, 0x8005, cover_from=ph.CRC_FROM_MAIN, init_ones=1)
prog += ph.crc_b(0, check=1, residue=0x800D)
prog += ph.reply(0, ph.REPLY_GOOD, 16, 0xD280, gap=3)   # SYNC 0x80, PID 0xD2, 3 bit times later

# CAN, channel B: append the CRC-15 to every frame it sends
prog += ph.crc_a(1, 15, 0x4599, cover_from=ph.CRC_FROM_START)
prog += ph.crc_b(1, append=1)
```

A read frame with the check on returns `('crc', channel, good, checked)` from `decode_return()`
just before its status. `branch(ch, rule, hit, miss, src=1, block=1)` makes a rule act on the
same result.

## 10BASE-T Ethernet and an ARP reply (v0.7.5)

ProEm sends and receives 10BASE-T at 50 MHz over the quad-SPI link; the host supplies the frame
check sequence and the link pulses. The helpers:

| Function | Does |
| --- | --- |
| `eth_rx_setup(ch=1, pin=6)` | Receive frames on one pin, continuously: wait for the SFD, read to TP_IDL, one status per frame |
| `eth_tx_setup(ch=0, pin=0)` | Manchester transmit on the data pin, complement on the pair pin, 7-byte preamble from START and HDR 1 to 6, TP_IDL at the end |
| `eth_tx_frame(ch, frame)` | One frame (destination to FCS): returns `(first, rest)`; `first` holds MAIN, the SFD and the first 19 bytes, and RUN WRITE |
| `eth_link_pulse(ch=0, pin=0)` | A 100 ns normal link pulse; send one at least every 16 ms between frames, then `eth_tx_setup` again |
| `crc32()`, `eth_fcs()`, `eth_fcs_ok()` | The CRC-32, a frame padded to 60 bytes with its FCS appended, and the check of a received frame |
| `arp_reply(frame, my_mac, my_ip)` | The reply to an ARP request for `my_ip`, with its FCS, or `None` |

An ARP responder, with `link` a quad-SPI link object that sends instruction bytes with HOST_FULL
checked before each `DATA` (as `QspiLink.send` in `qspi_rp2040.py` does) and collects what chain B
reads:

```python
MY_MAC, MY_IP = [0x02, 0x50, 0x72, 0x6F, 0x45, 0x6D], [192, 168, 1, 50]
link.send(ph.eth_rx_setup(1, pin=6) + ph.eth_tx_setup(0, pin=0))
while True:
    frame = link.next_frame(1)          # the 8-bit entries of one frame from chain B, ended by its status
    reply = ph.arp_reply(frame, MY_MAC, MY_IP) if ph.eth_fcs_ok(frame) else None
    if reply:
        first, rest = ph.eth_tx_frame(0, reply)
        link.send(first + rest)
```

`test/test.py` (`test_ethernet_arp_reply`) runs this exchange through the Tiny Tapeout pins, and
`sim/t_ethernet_tx.cpp` runs it with the frame timing measured. Two things matter on real
hardware. First, after the first 20 entries the host must keep up with the line, one `DATA` every
0.8 µs, which on an RP2040 means feeding the PIO by DMA or from C; the MicroPython loop in
`qspi_rp2040.py` is far too slow and the frame would end in an underrun. Second, the pins need
a line driver and magnetics to transmit, and a differential receiver (an RS-422 receiver or a
comparator) and magnetics to receive. This has not been tried with a network card.

## Line codes of your own (v0.8.0)

`proem_codes.py` turns a line code into the chip's tables. A code is a dictionary: `{(state, bit): (levels, next state)}`, at
most 8 states and 8 levels, starting in state 0. It works out the receiving table (at most 16 states) or says why it cannot.

```python
import proem_codes as pc
pc.setup(0, "bmc", send=True)                                   # one of the 27 built-in codes
MINE = {(0, 0): ("1100", 0), (0, 1): ("10", 0)}                 # or your own
pc.setup(0, MINE, send=True, raw=1, tail="10")                  # first entry as raw levels, 10 after the last bit
pc.setup(1, MINE, receive=True)                                 # START then looks for raw levels, the code starts right after
```

`python3 proem_codes.py` lists the built-in codes and `python3 proem_codes.py bmc` prints one as assembler lines
(`SYMTX`, `SYMRX`, `SYMSET`). A level can be `0` to `3`: the data pin plus twice the pair pin, at most 4 per data bit, and then the receiving table
has at most 8 states. Set `line(..., pin_b=)` and `out(..., pair=1)` with it; the ISA document shows how the two pins
become three or four voltages. In assembler such rows end with the word `two` (`SYMTX 1 1 1 next=0 two`, `SYMSET send two`).
Give `idle=0` or `idle=1` if the line can rest at that level before the first symbol. Three examples:
`examples/ws2812_symbols.pasm`, `examples/nec_ir_tx.pasm` and `examples/isdn_2b1q_tx.pasm`.

## Forwarding: bridges without the host (v0.7.6)

`out(ch, drive, ..., fwd=1)` sets `OUT` bit 0 on a chain: the data entries it receives go into the
other chain's host FIFO instead of to the host, so a write frame there sends them on. The host
still gets the receiving chain's statuses. A UART to SPI bridge is two programs and then nothing;
the README and the ISA document give the bytes, and `test/test.py` (`test_uart_to_spi_bridge`)
runs it through the Tiny Tapeout pins. Two rules: entries are copied as they are, so the
destination frame must take exactly what the source returns; and there is no flow control on the
line, so a source faster than its destination loses characters once about 64 are buffered.
