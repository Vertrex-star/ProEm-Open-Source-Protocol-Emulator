# =============================================================================
# Project: ProEm - Open Source Protocol Emulator
# File: host/proem_host.py
# Type: Host library (builds ISA instruction bytes for the host link)
# Author: Paul Vincent Bezzina
# Language: Python
# Description: Builds the instruction bytes of the ISA, decodes the results, and frames both for either host link (the UART
# pins, or quad SPI from v0.7.4). Also the SWD, JTAG and 10BASE-T (v0.7.5) host sequences built from existing instructions.
# =============================================================================

SYNC, ASYNC, GENERATE, RECOVER = 0, 1, 2, 3
CLOCK_HZ = 50_000_000


def _op(code, ch, n=0):
    return (code << 4) | (ch << 3) | (n & 7)


def start(ch, val, cyc, cap, wr, pin=0):
    return [_op(1, ch), (wr << 7) | (cap << 6) | (cyc & 15), pin & 7, val & 0xFF]


def hdr(ch, n, val, cyc, cap, wr, grp=0, sr=0, any_value=0, seek=0):
    return [_op(2, ch, n), (wr << 7) | (cap << 6) | (grp << 4) | (cyc & 15), (sr << 7) | (any_value << 6) | (seek << 5), val & 0xFF]


def main(ch, bits, direction, we=0, ack=0, pin=0, sr=0):
    return [_op(3, ch), (direction << 6) | (we << 5) | (ack << 4) | (sr << 3) | (pin & 7), (bits >> 8) & 0xFF, bits & 0xFF]


def end(ch, length, pin_a, pattern, pair=0, inv=0, err=0, pin_b=0):
    return [_op(4, ch), ((length & 31) << 3) | (pin_a & 7), (pair << 7) | (inv << 6) | (err << 5) | (pin_b & 7), (pattern >> 8) & 0xFF, pattern & 0xFF]


def order(ch, msb):
    return [_op(6, ch, msb)]


def run(ch, mode=0):
    return [_op(7, ch, mode)]


def halt(ch):
    return [_op(8, ch)]


def clear(ch):
    return [_op(9, ch)]


def wdog(ch, limit):
    return [_op(5, ch), (limit >> 8) & 0xFF, limit & 0xFF]


def line(ch, code, pin_a, stuff=0, pin_b=0, inv=0, sany=0, boundary=0):
    v = (code << 13) | (inv << 12) | (boundary << 11) | ((pin_a & 7) << 8) | (sany << 7) | ((stuff & 15) << 3) | (pin_b & 7)
    return [_op(0xA, ch), (v >> 8) & 0xFF, v & 0xFF]


def clock(ch, src, div, pin=0, edge=0, idle=0, etk=0):
    v = (src << 30) | (edge << 28) | (idle << 27) | ((pin & 7) << 24) | (etk << 22) | (div & 0x3FFFFF)
    return [_op(0xB, ch), (v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]


def out(ch, drive, idle=0, pair=0, eop=0, i2c=0, cshigh=0, fwd=0):
    """OUT. fwd=1 (v0.7.6): this chain's received data entries go into the other chain's host FIFO, not to the host."""
    return [_op(0xD, ch), (drive << 6) | (idle << 5) | (pair << 4) | (eop << 3) | (i2c << 2) | (cshigh << 1) | (fwd & 1)]


def data(ch, length, val):
    return [_op(0xC, ch, length - 1), val & 0xFF]


def level_bits(text, two_pins=0):
    """Line levels as text, first one first, to the byte the chip wants (first one in bit 0).

    On a two-pin line a level is 0 to 3: 1 for the data pin high, plus 2 for the pair pin high.
    """
    return sum(int(c) << ((2 if two_pins else 1) * i) for i, c in enumerate(text))


def symtx(ch, state, bit, levels, nxt, two_pins=0):
    """SYMTX (v0.8): in this state a data bit is sent as these line levels ("110", at most 8, "" for none), then go to nxt.

    two_pins: the levels are for a two-pin line, digits 0 to 3 and at most 4 of them.
    """
    return [_op(0xF, ch, 5), (state & 7) << 5 | (bit & 1) << 4 | len(levels), level_bits(levels, two_pins), nxt & 7]


def symrx(ch, state, low, high):
    """SYMRX (v0.8): what a low and a high level mean in this state, each (error, data bits as "", "0", "01"..., next state).

    A two-pin line has 8 states of four levels: state s with the pair pin low is written as 2s here, with it high as 2s + 1.
    """
    def cell(row):
        error, bits, nxt = row
        out = {0: 0, 1: 4}.get(len(bits), 1) | sum(int(b) << (i + 1) for i, b in enumerate(bits))
        return (1 if error else 0) << 7 | out << 4 | (nxt & 15)
    return [_op(0xF, ch, 6), state & 15, cell(low), cell(high)]


def symset(ch, send=0, receive=0, always=0, raw=0, tail="", two_pins=0):
    """SYMSET (v0.8): turn the send and receive tables on. raw entries open a sent frame as levels, tail closes it."""
    return [_op(0xF, ch, 7), (1 if send else 0) << 7 | (1 if receive else 0) << 6 | (1 if always else 0) << 5 | (1 if two_pins else 0) << 4 | len(tail),
            level_bits(tail, two_pins), raw & 7]


REPLY_OFF, REPLY_GOOD, REPLY_BAD, REPLY_ALWAYS = 0, 1, 2, 3
CRC_FROM_START, CRC_FROM_MAIN = 0, 7


def branch(ch, rule, hit, miss, src, block, mask=0, value=0):
    return [_op(0xF, ch, rule), (hit << 6) | (miss << 4) | (src << 3) | (block & 7), mask & 0xFF, value & 0xFF]


def crc_a(ch, width, poly, cover_from=CRC_FROM_MAIN, init_ones=0):
    return [_op(0xF, ch, 2), (((width - 1) & 15) << 4) | ((cover_from & 7) << 1) | (init_ones & 1), (poly >> 8) & 0xFF, poly & 0xFF]


def crc_b(ch, on=1, check=0, append=0, invert=0, residue=0, bytes_only=0, span=0):
    return [_op(0xF, ch, 3), (on << 7) | (check << 6) | (append << 5) | (invert << 4) | (bytes_only << 3) | (span << 2), (residue >> 8) & 0xFF, residue & 0xFF]


def reply(ch, when, length, pattern, gap=0):
    return [_op(0xF, ch, 4), ((when & 3) << 6) | (((length - 1) & 15) << 2) | (gap & 3), (pattern >> 8) & 0xFF, pattern & 0xFF]


def crc_wire(bits, width, poly, init_ones=0):
    shift = 16 - width
    crc = (0xFFFF << shift) & 0xFFFF if init_ones else 0
    for b in bits:
        fb = ((crc >> 15) & 1) ^ b
        crc = (crc << 1) & 0xFFFF
        if fb:
            crc ^= (poly << shift) & 0xFFFF
    return crc >> shift


def uart_divider(baud):
    return round(CLOCK_HZ / baud)


def uart_tx_setup(ch, baud):
    div = uart_divider(baud)
    return (clear(ch) + order(ch, 0) + line(ch, 0, 0) + clock(ch, ASYNC, div)
            + out(ch, 3, idle=1) + start(ch, 0x00, 1, 0, 1) + main(ch, 9, 1))


def uart_tx_byte(ch, value):
    return data(ch, 8, value) + data(ch, 1, 1)


def uart_tx(ch, baud, payload, preload=4):
    first = uart_tx_setup(ch, baud)
    for b in payload[:preload]:
        first += uart_tx_byte(ch, b)
    first += run(ch, 0)
    rest = []
    for b in payload[preload:]:
        rest += uart_tx_byte(ch, b)
    return first, rest


def decode_return(stream):
    events = []
    for i in range(0, len(stream) - 1, 2):
        head, value = stream[i], stream[i + 1]
        if (head & 0xC0) == 0xC0:
            events.append(("link", value))
        elif (head & 0xC0) == 0x80:
            ch = (head >> 5) & 1
            length = head & 0x0F
            if length == 0x0F:
                events.append(("status", ch, value))
            elif length == 0x0E:
                events.append(("crc", ch, value & 1, (value >> 1) & 1))
            else:
                events.append(("data", ch, length, value))
    return events


# -----------------------------------------------------------------------------
# Quad-SPI host link (v0.7.4). Hold LINK_SEL (ui[2]) high while rst_n rises and for 4 clocks after; the chip then takes
# instructions on IN[3:0] (ui[7:4]) and returns results on OUT[3:0] (uo[3:0]), SCK on ui[0], CS_n on ui[1]. SPI mode 0:
# SCK idles low, both sides drive on the falling edge and sample on the rising edge, high nibble first, one byte every two
# SCK cycles in each direction at once. Timing in chip clocks (sim/t_qspi.cpp and formal/qspi_target.sby):
#   each SCK level >= QSPI_MIN_HALF clocks (SCK up to clk/6, 8.3 MHz at 50 MHz);
#   CS_n low >= QSPI_CS_SETUP clocks before the first rising edge, and high >= QSPI_CS_SETUP clocks between transactions;
#   SCK low when CS_n changes.
# A side with nothing to send sends 0x00: to the chip 0x00 is the NOP instruction, and from the chip 0x00 between messages
# is fill (every message's first byte has its top bit set). CS_n may go high at any point: a half-sent byte is dropped by
# the chip and a half-read one is sent again, so nothing is lost or repeated.
# Flow control: before each DATA instruction, wait while HOST_FULL of its channel (uo[4] for A, uo[5] for B on this link) is
# high, read at least QSPI_FULL_SETTLE clocks after the SCK rise that completed the previous instruction.
# -----------------------------------------------------------------------------
QSPI_MIN_HALF = 3
QSPI_CS_SETUP = 5
QSPI_FULL_SETTLE = 5


def qspi_nibbles(data):
    """The nibbles to put on IN[3:0], one per SCK rising edge, high nibble first."""
    out = []
    for b in data:
        out += [(b >> 4) & 15, b & 15]
    return out


def qspi_join(nibbles):
    """Bytes from nibbles read on OUT[3:0] at each SCK rising edge, high nibble first (a trailing odd nibble is dropped)."""
    return [((nibbles[i] & 15) << 4) | (nibbles[i + 1] & 15) for i in range(0, len(nibbles) - 1, 2)]


class QspiReturn:
    """Turns the bytes read on OUT[3:0] into the events of decode_return(), skipping the 0x00 fill between messages.
    Keep one instance for the whole session: a message may be split across transactions."""

    def __init__(self):
        self.head = None

    def feed(self, data):
        events = []
        for b in data:
            if self.head is None:
                if b:
                    self.head = b
                continue
            events += decode_return([self.head, b])
            self.head = None
        return events


def is_data_instruction(first_byte):
    """True for the first byte of a DATA instruction, the only one that writes the host FIFO (check HOST_FULL first)."""
    return (first_byte >> 4) == 0xC


# Operand bytes after each opcode (control_unit.sv): START, HDR, MAIN, BRANCH/CRC/REPLY 3; END, CLOCK 4; WDOG, LINE, LINK 2;
# DATA, OUT 1; NOP, ORDER, RUN, HALT, CLEAR none.
_OPERANDS = {0x1: 3, 0x2: 3, 0x3: 3, 0xF: 3, 0x4: 4, 0xB: 4, 0x5: 2, 0xA: 2, 0xE: 2, 0xC: 1, 0xD: 1}


def split_instructions(program):
    """Split instruction bytes into whole instructions, so a host can check HOST_FULL before each DATA."""
    out = []
    i = 0
    while i < len(program):
        n = 1 + _OPERANDS.get(program[i] >> 4, 0)
        out.append(list(program[i:i + n]))
        i += n
    return out


# -----------------------------------------------------------------------------
# Serial Wire Debug host on chain A (tested in sim/t_swd.cpp). Pins: SWDIO on uio[0], SWCLK on uio[2] (read back on
# pin 2). Only existing instructions are used. After a frame, wait until SELECT_A (uo_out[6]) is high again before CLEAR or reconfiguring, because the status can arrive while the last
# bits are still leaving the pin.
# -----------------------------------------------------------------------------
KEEP, GO_READ, GO_WRITE, ABORT = 0, 1, 2, 3


def _bytes_to_data(ch, values):
    out_bytes = []
    for v in values:
        out_bytes += data(ch, 8, v)
    return out_bytes


def swd_setup(half=5, limit=4000):
    """Chain A as SWD host: SWCLK generated at 50 MHz / (2 * half), SWDIO push-pull, released for read bits."""
    return clear(0) + order(0, 0) + line(0, 0, 0) + clock(0, GENERATE, half, pin=2) + out(0, 1) + wdog(0, limit)


def swd_raw(values):
    """One frame of raw bits, LSB first (line reset, switch sequence, idle cycles). RUN WRITE, so it runs once."""
    prog = start(0, values[0], 8, 0, 1)
    if len(values) > 1:
        prog += main(0, 8 * (len(values) - 1), 1) + _bytes_to_data(0, values[1:])
    return prog + run(0, 2)


def swd_switch_frames():
    """JTAG-to-SWD: 56 ones, 0xE79E, 56 ones (line reset), then idle. Send each frame, waiting for its status."""
    return [swd_raw([0xFF] * 7 + [0x9E]), swd_raw([0xE7] + [0xFF] * 7), swd_setup() + swd_raw([0x00, 0x00])]


def swd_line_reset_frames():
    """A line reset after an unanswered request: at least 50 ones, then idle cycles."""
    return [swd_setup() + swd_raw([0xFF] * 7), swd_raw([0x00, 0x00])]


def swd_transaction_config():
    """Loaded once after the switch or a line reset. The target changes SWDIO on the rising edge and the chip samples
    just before its own rising edge, so two bits are read before the acknowledge: request, then 2 + 3 + 33 clocks,
    which is exactly a read (turnaround, ACK, data, parity, turnaround) or a write (turnaround, ACK, turnaround, data,
    parity). Only ACK OK (001) lets the frame continue."""
    return (hdr(0, 1, 0, 2, 0, 0, any_value=1) + hdr(0, 2, 0, 3, 1, 0, any_value=1)
            + branch(0, 0, KEEP, ABORT, 0, 2, 0x07, 0x01) + main(0, 33, 2))


def swd_request(ap, rnw, addr):
    par = ap ^ rnw ^ (addr & 1) ^ (addr >> 1)
    return 1 | (ap << 1) | (rnw << 2) | ((addr & 1) << 3) | ((addr >> 1) << 4) | (par << 5) | (1 << 7)


def swd_read(ap, addr):
    """Returns ACK as a 3-bit entry, then 32 data bits and parity (4 x 8 + 1), then the status."""
    return start(0, swd_request(ap, 1, addr), 8, 0, 1) + run(0, 1)


def swd_write(ap, addr, value):
    """Returns the ACK entry and the status. On WAIT or FAULT send halt(0) to drop the unused DATA entries."""
    par = bin(value & 0xFFFFFFFF).count("1") & 1
    return (start(0, swd_request(ap, 0, addr), 8, 0, 1)
            + _bytes_to_data(0, [(value >> s) & 0xFF for s in (0, 8, 16, 24)]) + data(0, 1, par) + run(0, 2))


# -----------------------------------------------------------------------------
# JTAG host on both chains (tested in sim/t_jtag.cpp). Pins: TMS uio[0] (A data), TCK uio[2] (A clock), TDI uio[3]
# (B data), TDO on uio[6]. Chain A clocks TMS; chain B, clocked by TCK, sends TDI (write scans) or reads TDO while
# holding TDI at 1 (read scans). A full scan, any TDI with TDO captured, is in sim/t_jtag.cpp (v0.8.0, a two-pin line code).
# -----------------------------------------------------------------------------
def _bits_to_data(ch, bits):
    prog = []
    for i in range(0, len(bits), 8):
        chunk = bits[i:i + 8]
        prog += data(ch, len(chunk), sum(b << k for k, b in enumerate(chunk)))
    return prog


def jtag_setup(half=5, limit=60000):
    return clear(0) + order(0, 0) + line(0, 0, 0) + clock(0, GENERATE, half, pin=2) + out(0, 3, idle=1) + wdog(0, limit)


def jtag_tms(tms):
    """Chain A frame: TCK runs for len(tms) cycles carrying the TMS bits."""
    return start(0, tms[0], 1, 0, 1) + main(0, len(tms) - 1, 1) + _bits_to_data(0, tms[1:]) + run(0, 2)


def jtag_tdi_sender(tdi, limit=60000):
    """Chain B sends one TDI bit per TCK cycle (load before jtag_tms)."""
    return (clear(1) + order(1, 0) + line(1, 0, 3) + clock(1, SYNC, 0, pin=2) + out(1, 3, idle=1) + wdog(1, limit)
            + start(1, tdi[0], 1, 0, 1) + main(1, len(tdi) - 1, 1) + _bits_to_data(1, tdi[1:]) + run(1, 2))


def jtag_tdo_reader(cycles, limit=60000):
    """Chain B samples TDO on every TCK rising edge of the next scan, holding TDI at 1 (load before jtag_tms)."""
    return (clear(1) + order(1, 0) + line(1, 0, 6) + clock(1, SYNC, 0, pin=2) + out(1, 3, idle=1) + wdog(1, limit)
            + start(1, 0, 0, 0, 0, pin=2) + main(1, cycles, 0, pin=6) + run(1, 0))


def jtag_reset():
    return [1, 1, 1, 1, 1, 0]


def jtag_dr_tms(n):
    """From Run-Test/Idle: shift n DR bits (first shift is cycle 3) and return to Run-Test/Idle."""
    return [1, 0, 0] + [0] * (n - 1) + [1, 1, 0]


def jtag_ir_tms(n):
    """From Run-Test/Idle: shift n IR bits (first shift is cycle 4) and return to Run-Test/Idle."""
    return [1, 1, 0, 0] + [0] * (n - 1) + [1, 1, 0]


# -----------------------------------------------------------------------------
# 10BASE-T Ethernet at 50 MHz (tested in sim/t_ethernet_tx.cpp and test/test.py, v0.7.5). Quad-SPI host link only: a
# DATA entry costs 24 clocks on that link and a byte takes 40 on the line, so the host keeps ahead; on the UART pins it
# cannot. Transmit on a channel's data pin with its pair pin as the complement (TD+ and TD-, through a line driver and
# the magnetics); receive on any pin through a receiver (an RS-422 receiver or a comparator) and the magnetics. The host
# computes and checks the CRC-32 frame check sequence (ProEm's CRC unit is at most 16 bits wide). The host also sends
# a normal link pulse at least every 16 ms (eth_link_pulse), or a network card reports no link.
# -----------------------------------------------------------------------------
ETH_DIV = 5          # clocks per bit at 50 MHz; transmit half bits are 2 and 3 clocks (40 and 60 ns)
ETH_PRELOAD = 20     # entries loaded before RUN WRITE (the host FIFO holds 32)


def crc32(data_bytes):
    """IEEE 802.3 CRC-32, as sent in the frame check sequence (reflected, initial and final value all ones)."""
    c = 0xFFFFFFFF
    for b in data_bytes:
        c ^= b
        for _ in range(8):
            c = (c >> 1) ^ (0xEDB88320 if c & 1 else 0)
    return c ^ 0xFFFFFFFF


def eth_fcs(frame):
    """Destination .. payload (padded to 60 bytes) -> the same with the four FCS bytes, low byte first."""
    frame = list(frame) + [0] * max(0, 60 - len(frame))
    c = crc32(frame)
    return frame + [(c >> (8 * i)) & 0xFF for i in range(4)]


def eth_fcs_ok(frame):
    """True if a received frame (destination .. FCS) has a good FCS: the CRC over all of it leaves 0x2144DF1C."""
    return len(frame) >= 64 and crc32(frame) == 0x2144DF1C


def eth_tx_setup(ch=0, pin=0):
    """Manchester transmit on the data pin, complement on the pair pin, TP_IDL after the frame. START and HDR 1..6 send
    the 56-bit preamble; each frame then sends the SFD and the frame from DATA (eth_tx_frame)."""
    prog = halt(ch) + clear(ch) + line(ch, 3, pin) + clock(ch, RECOVER, ETH_DIV) + out(ch, 1, pair=1, eop=1)
    prog += start(ch, 0x55, 8, 0, 1)
    for n in range(1, 7):
        prog += hdr(ch, n, 0x55, 8, 0, 1)
    return prog


def eth_tx_frame(ch, frame, preload=ETH_PRELOAD):
    """One frame (destination .. FCS) after eth_tx_setup. Returns (first, rest): send first, then rest with HOST_FULL
    checked before each DATA. MAIN covers the SFD and the frame."""
    wire = [0xD5] + list(frame)
    first = main(ch, 8 * len(wire), 1)
    rest = []
    for i, b in enumerate(wire):
        (first if i < preload else rest).extend(data(ch, 8, b))
    return first + run(ch, 2), rest


def eth_rx_setup(ch=1, pin=6):
    """Receive frames on one pin, continuously: wait for the SFD, read the frame until TP_IDL (eight bit times high on
    the raw line), one status per frame. LINE, CLOCK, START, MAIN and END must all name the same pin."""
    return (halt(ch) + clear(ch) + line(ch, 3, pin) + clock(ch, RECOVER, ETH_DIV, pin=pin, etk=1)
            + start(ch, 0xD5, 8, 0, 0, pin=pin) + main(ch, 0, 0, we=1, pin=pin) + end(ch, 8, pin, 0xFF) + run(ch, 0))


def eth_link_pulse(ch=0, pin=0):
    """A normal link pulse: 100 ns high, as a 2-bit NRZ frame (1 then 0) at 10 Mb/s. Reload eth_tx_setup afterwards."""
    return halt(ch) + clear(ch) + line(ch, 0, pin) + clock(ch, ASYNC, ETH_DIV) + out(ch, 1, pair=1) + start(ch, 0x01, 2, 0, 1) + run(ch, 2)


def arp_reply(frame, my_mac, my_ip):
    """If frame (destination .. FCS, as received) is an ARP request for my_ip, return the reply (with its FCS) to send;
    otherwise None."""
    f = list(frame)
    if len(f) < 42 or f[12:14] != [0x08, 0x06] or f[14:22] != [0x00, 0x01, 0x08, 0x00, 0x06, 0x04, 0x00, 0x01]:
        return None
    if f[38:42] != list(my_ip):
        return None
    sender_mac, sender_ip = f[22:28], f[28:32]
    reply_frame = (sender_mac + list(my_mac) + [0x08, 0x06]
                   + [0x00, 0x01, 0x08, 0x00, 0x06, 0x04, 0x00, 0x02]
                   + list(my_mac) + list(my_ip) + sender_mac + sender_ip)
    return eth_fcs(reply_frame)
