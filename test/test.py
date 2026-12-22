# =============================================================================
# Project: ProEm - Open Source Protocol Emulator
# File: test/test.py
# Type: Test, pin level (cocotb, runs on RTL and on the gate-level netlist)
# Device under test: tt_um_vertrex_star_proem (src/top/tt_um_vertrex_star_proem.sv)
# Author: Paul Vincent Bezzina
# Language: Python (cocotb)
# Description:
# =============================================================================

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, Timer

INS_R = 8
RX_PIN = 3  # ui_in[3]: instructions to the chip (Tiny Tapeout UART RX)
TX_PIN = 4  # uo_out[4]: replies from the chip (Tiny Tapeout UART TX)
SYNC, ASYNC, GENERATE, RECOVER = 0, 1, 2, 3


class Link:
    def __init__(self, dut, channel=0):
        self.dut = dut
        self.channel = channel
        self.got = [[], []]
        self.status = [[], []]
        self.events = []

    def op(self, code, n=0):
        return (code << 4) | (self.channel << 3) | (n & 7)

    def start(self, val, cyc, cap, wr, pin=0):
        return [self.op(1), (wr << 7) | (cap << 6) | (cyc & 15), pin & 7, val & 0xFF]

    def hdr(self, n, val, cyc, cap, wr, grp=0, sr=0, any_value=0):
        return [self.op(2, n), (wr << 7) | (cap << 6) | (grp << 4) | (cyc & 15), (sr << 7) | (any_value << 6), val & 0xFF]

    def branch(self, rule, hit, miss, src, block, mask, value):
        return [self.op(0xF, rule), (hit << 6) | (miss << 4) | (src << 3) | (block & 7), mask & 0xFF, value & 0xFF]

    def main(self, bits, direction, we=0, ack=0, pin=0, sr=0):
        return [self.op(3), (direction << 6) | (we << 5) | (ack << 4) | (sr << 3) | (pin & 7), (bits >> 8) & 0xFF, bits & 0xFF]

    def order(self, msb):
        return [self.op(6, msb)]

    def run(self, mode=0):
        return [self.op(7, mode)]

    def line(self, code, pin_a, stuff=0, pin_b=0, inv=0, sany=0):
        v = (code << 13) | (inv << 12) | ((pin_a & 7) << 8) | (sany << 7) | ((stuff & 15) << 3) | (pin_b & 7)
        return [self.op(0xA), (v >> 8) & 0xFF, v & 0xFF]

    def clock(self, src, div, pin=0, edge=0, idle=0, etk=0):
        v = (src << 30) | (edge << 28) | (idle << 27) | ((pin & 7) << 24) | (etk << 22) | (div & 0xFFFF)
        return [self.op(0xB), (v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]

    def out(self, drive, idle=0, pair=0, eop=0, i2c=0, cshigh=0):
        return [self.op(0xD), (drive << 6) | (idle << 5) | (pair << 4) | (eop << 3) | (i2c << 2) | (cshigh << 1)]

    def data(self, length, val):
        return [self.op(0xC, length - 1), val & 0xFF]

    async def send_byte(self, b):
        bits = [0] + [(b >> i) & 1 for i in range(8)] + [1, 1]
        for level in bits:
            self.dut.ui_in.value = level << RX_PIN
            await ClockCycles(self.dut.clk, INS_R)

    async def send(self, program):
        for b in program:
            await self.send_byte(b)
        await ClockCycles(self.dut.clk, 8)

    async def monitor(self):
        state = 0
        count = 0
        bit = 0
        value = 0
        pending = []
        while True:
            await RisingEdge(self.dut.clk)
            try:
                level = (int(self.dut.uo_out.value) >> TX_PIN) & 1
            except ValueError:
                continue
            if state == 0:
                if not level:
                    state = 1
                    count = INS_R // 2
                continue
            count -= 1
            if count > 0:
                continue
            if state == 1:
                if level:
                    state = 0
                else:
                    state = 2
                    bit = 0
                    value = 0
                    count = INS_R
            elif state == 2:
                value |= level << bit
                bit += 1
                count = INS_R
                if bit == 8:
                    state = 3
            else:
                state = 0
                pending.append(value)
                if len(pending) == 2:
                    head, val = pending
                    pending = []
                    if (head & 0xC0) == 0xC0:
                        self.events.append(val)
                    else:
                        c = (head >> 5) & 1
                        length = head & 15
                        if length == 15:
                            self.status[c].append(val)
                        else:
                            self.got[c].append((length, val))

    async def quiet(self, limit=200000):
        idle = 0
        for _ in range(limit):
            await RisingEdge(self.dut.clk)
            try:
                level = (int(self.dut.uo_out.value) >> TX_PIN) & 1
            except ValueError:
                level = 1
            idle = idle + 1 if level else 0
            if idle > 30 * INS_R:
                return


# Quad-SPI host link (LINK_SEL = ui_in[2] high through reset): SCK ui_in[0], CS_n ui_in[1], IN[3:0] ui_in[7:4], OUT[3:0]
# uo_out[3:0]. SPI mode 0, high nibble first, a byte every two SCK cycles in each direction; 0x00 means "nothing".
SCK_PIN, CS_PIN, SEL_PIN = 0, 1, 2
Q_HALF = 3  # SCK half period in clocks: SCK at clk/6, the fastest the link allows


class QspiLink(Link):
    def __init__(self, dut, channel=0):
        super().__init__(dut, channel)
        self.need = None
        self.decoder = None
        self.lock = False

    def pins(self, sck, cs_n, nibble):
        self.dut.ui_in.value = (nibble << 4) | (1 << RX_PIN) | (1 << SEL_PIN) | (cs_n << CS_PIN) | (sck << SCK_PIN)

    def take(self, b):
        """Decode with the host library's QspiReturn, so the library is tested against the chip too."""
        if self.decoder is None:
            self.decoder = ph.QspiReturn()
        for e in self.decoder.feed([b]):
            if e[0] == "link":
                self.events.append(e[1])
            elif e[0] == "status":
                self.status[e[1]].append(e[2])
            elif e[0] == "crc":
                self.got[e[1]].append((14, e[2] | (e[3] << 1)))
            else:
                self.got[e[1]].append((e[2], e[3]))
        self.need = self.decoder.head

    async def transaction(self, out, flow=None):
        """One CS_n-low transaction: send the bytes in out, return the bytes read back. flow[i] marks the first byte of a
        DATA instruction: SCK is held low before it while that channel's HOST_FULL (uo_out[4] A, [5] B) is high."""
        while self.lock:
            await RisingEdge(self.dut.clk)
        self.lock = True
        back = []
        self.pins(0, 0, 0)
        await ClockCycles(self.dut.clk, 6)
        for i, b in enumerate(out):
            hi = 0
            for k, nib in enumerate(((b >> 4) & 15, b & 15)):
                self.pins(0, 0, nib)
                await ClockCycles(self.dut.clk, Q_HALF)
                if k == 0 and flow and flow[i]:
                    while (int(self.dut.uo_out.value) >> (5 if (b >> 3) & 1 else 4)) & 1:
                        await RisingEdge(self.dut.clk)
                o = int(self.dut.uo_out.value) & 15
                self.pins(1, 0, nib)
                await ClockCycles(self.dut.clk, Q_HALF)
                if k == 0:
                    hi = o
                else:
                    back.append((hi << 4) | o)
        self.pins(0, 0, 0)
        await ClockCycles(self.dut.clk, Q_HALF)
        self.pins(0, 1, 0)
        await ClockCycles(self.dut.clk, 6)
        self.lock = False
        for b in back:
            self.take(b)
        return back

    async def send(self, program):
        for i in range(0, len(program), 16):
            await self.transaction(program[i:i + 16])
        await ClockCycles(self.dut.clk, 8)

    async def send_flow(self, program):
        """Send whole instructions, up to 16 bytes per transaction, honouring HOST_FULL before each DATA."""
        out, flow = [], []
        for ins in ph.split_instructions(program):
            if len(out) + len(ins) > 16:
                await self.transaction(out, flow)
                out, flow = [], []
            flow += [ph.is_data_instruction(ins[0])] + [False] * (len(ins) - 1)
            out += ins
        if out:
            await self.transaction(out, flow)
        await ClockCycles(self.dut.clk, 8)

    async def monitor(self):
        return

    async def quiet(self, limit=200000):
        """Poll with 0x00 until nothing has come back for a while (and no message is half read)."""
        idle = 0
        for _ in range(limit // 200):
            back = await self.transaction([0] * 8)
            idle = 0 if any(back) or self.need is not None else idle + 1
            if idle > 6:
                return


async def power_on_qspi(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    dut.ena.value = 1
    dut.ext_in.value = 0xFF
    dut.loop_uart.value = 0
    dut.loop_select.value = 0
    dut.i2c_bridge.value = 0
    link = QspiLink(dut)
    link.pins(0, 1, 0)
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 20)
    return link


async def power_on(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    dut.ena.value = 1
    dut.ui_in.value = 1 << RX_PIN
    dut.ext_in.value = 0xFF
    dut.loop_uart.value = 0
    dut.loop_select.value = 0
    dut.i2c_bridge.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 20)
    link = Link(dut)
    cocotb.start_soon(link.monitor())
    await link.send_byte(0x55)
    await ClockCycles(dut.clk, 8)
    return link


@cocotb.test()
async def test_autobaud_and_errors(dut):
    link = await power_on(dut)
    assert (int(dut.uo_out.value) >> 1) & 1 == 1, "BAUD_LOCKED did not go high after 0x55"
    assert int(dut.uio_oe.value) == 0, "outputs must be off after reset"
    await link.send([0xF7, 0x09, 0, 0])
    await link.quiet()
    dut._log.info(f"link events {link.events}")
    assert link.events and (link.events[0] & 2), f"an invalid instruction (SYMSET with a tail of 9) should give cmd_error, got {link.events}"


@cocotb.test()
async def test_uart_loopback(dut):
    link = await power_on(dut)
    dut.loop_uart.value = 1
    r = 16
    link.channel = 0
    await link.send(link.line(0, 0) + link.clock(ASYNC, r) + link.start(0x00, 1, 0, 0, 0) + link.main(9, 0) + link.run(0))
    link.channel = 1
    program = link.line(0, 0) + link.clock(ASYNC, r) + link.out(3, 1) + link.start(0x00, 1, 0, 1) + link.main(9, 1)
    for ch in b"Hi!":
        program += link.data(8, ch) + link.data(1, 1)
    await link.send(program + link.run(0))
    assert (int(dut.uio_oe.value) >> 3) & 1 == 1, "B_DATA should be driven"
    await ClockCycles(dut.clk, 3 * 10 * r + 200)
    await link.quiet()
    dut._log.info(f"A read {link.got[0]}, status A {link.status[0]}, B {link.status[1]}")
    expected = []
    for ch in b"Hi!":
        expected += [(8, ch), (1, 1)]
    assert link.got[0] == expected, f"channel A read {link.got[0]}"
    assert link.status[0] == [1, 1, 1], f"channel A status {link.status[0]}"
    assert link.status[1] == [1, 1, 1], f"channel B status {link.status[1]}"


@cocotb.test()
async def test_spi_loopback(dut):
    link = await power_on(dut)
    dut.loop_select.value = 1
    link.channel = 1
    await link.send(link.order(1) + link.line(0, 0) + link.clock(SYNC, 0, 2, 0) + link.start(0, 0, 0, 0, 6) + link.main(16, 0, 0, 0, 0) + link.run(0))
    link.channel = 0
    await link.send(link.order(1) + link.line(0, 0) + link.clock(GENERATE, 4, 2, 0, 0) + link.out(3, 0) + link.start(0, 0, 0, 1) + link.main(16, 1) + link.data(8, 0xA5) + link.data(8, 0x3C) + link.run(0))
    await ClockCycles(dut.clk, 400)
    await link.quiet()
    dut._log.info(f"B read {link.got[1]}, status A {link.status[0]}, B {link.status[1]}")
    assert link.got[1] == [(8, 0xA5), (8, 0x3C)], f"channel B read {link.got[1]}"
    assert link.status[0] == [1], f"channel A status {link.status[0]}"
    assert link.status[1] == [1], f"channel B status {link.status[1]}"


@cocotb.test()
async def test_i2c_target_loopback(dut):
    link = await power_on(dut)
    dut.i2c_bridge.value = 1
    link.channel = 1
    await link.send(link.order(1) + link.line(0, 0) + link.clock(SYNC, 0, 2, 0) + link.out(2, 0, 0, 0, 1) + link.start(0, 0, 0, 0)
                    + link.hdr(1, 0x42, 7, 0, 0) + link.hdr(2, 0, 1, 1, 0, 0, 0, 1) + link.hdr(3, 0, 1, 0, 1)
                    + link.branch(0, 2, 1, 0, 2, 0x01, 0x01) + link.main(64, 2, 1, 1, 0) + link.run(0))
    link.channel = 0
    await link.send(link.order(1) + link.line(0, 0) + link.clock(GENERATE, 60, 2, 0, 1) + link.out(2, 1, 0, 0, 1)
                    + link.start(0x84, 8, 0, 1) + link.hdr(1, 0, 1, 0, 0) + link.main(16, 1, 0, 1)
                    + link.data(8, 0x11) + link.data(8, 0x22) + link.run(2))
    await ClockCycles(dut.clk, 6000)
    await link.quiet()
    dut._log.info(f"target read {link.got[1]}, status A {link.status[0]}, B {link.status[1]}")
    assert link.got[1] == [(1, 0), (8, 0x11), (8, 0x22)], f"target read {link.got[1]}"
    assert link.status[0] == [1], f"controller status {link.status[0]}"
    assert link.status[1] == [1], f"target status {link.status[1]}"


import os
import sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "host"))
import proem_host as ph
import proem_codes as pc
import proem_asm


async def uart_receiver(dut, pin, clocks_per_bit, heard):
    while True:
        await RisingEdge(dut.clk)
        line_level = (int(dut.uio_out.value) >> pin) & 1 if (int(dut.uio_oe.value) >> pin) & 1 else 1
        if line_level == 0:
            await ClockCycles(dut.clk, clocks_per_bit // 2)
            value = 0
            for i in range(8):
                await ClockCycles(dut.clk, clocks_per_bit)
                value |= ((int(dut.uio_out.value) >> pin) & 1) << i
            await ClockCycles(dut.clk, clocks_per_bit)
            if (int(dut.uio_out.value) >> pin) & 1:
                heard.append(value)


@cocotb.test()
async def test_send_uart_A0000(dut):
    link = await power_on(dut)
    baud = 115200
    message = b"A0000"
    first, rest = ph.uart_tx(0, baud, message)
    dut._log.info("first batch: " + " ".join(f"{b:02X}" for b in first))
    dut._log.info("then:        " + " ".join(f"{b:02X}" for b in rest))
    heard = []
    cocotb.start_soon(uart_receiver(dut, 0, ph.uart_divider(baud), heard))
    await link.send(first)
    await link.send(rest)
    await ClockCycles(dut.clk, len(message) * 10 * ph.uart_divider(baud) + 2000)
    await link.quiet()
    dut._log.info(f"receiver on uio[0] heard {bytes(heard)}, status {link.status[0]}")
    assert bytes(heard) == message
    assert link.status[0] == [1] * len(message)


@cocotb.test()
async def test_crc_append_and_check(dut):
    link = await power_on(dut)
    dut.loop_uart.value = 1
    r = 16
    payload = [0x31, 0xC5]
    bits = [(b >> k) & 1 for b in payload for k in range(8)]
    crc = ph.crc_wire(bits, 8, 0x07)
    crc_byte = sum(((crc >> (7 - k)) & 1) << k for k in range(8))
    for residue, good in ((0x00, 1), (0x5A, 0)):
        link.got = [[], []]
        link.status = [[], []]
        link.channel = 0
        await link.send(link.line(0, 0) + link.clock(ASYNC, r) + link.start(0x00, 1, 0, 0, 0) + link.main(24, 0)
                        + ph.crc_a(0, 8, 0x07) + ph.crc_b(0, check=1, residue=residue) + link.run(0))
        link.channel = 1
        await link.send(link.line(0, 0) + link.clock(ASYNC, r) + link.out(3, 1) + link.start(0x00, 1, 0, 1) + link.main(16, 1)
                        + ph.crc_a(1, 8, 0x07) + ph.crc_b(1, append=1) + link.data(8, payload[0]) + link.data(8, payload[1]) + link.run(2))
        await ClockCycles(dut.clk, 30 * r + 200)
        await link.quiet()
        dut._log.info(f"A read {link.got[0]}, status A {link.status[0]}, B {link.status[1]}")
        assert link.got[0] == [(8, payload[0]), (8, payload[1]), (8, crc_byte), (14, 2 | good)], f"channel A read {link.got[0]}"
        assert link.status[0] == [1], f"channel A status {link.status[0]}"
        assert link.status[1] == [1], f"channel B status {link.status[1]}"


@cocotb.test()
async def test_qspi_link(dut):
    link = await power_on_qspi(dut)
    assert int(dut.uio_oe.value) == 0, "outputs must be off after reset"
    assert int(dut.uo_out.value) & 0x1F == 0, f"quad-SPI idle: OUT[3:0] and HOST_FULL_A low, got uo_out={int(dut.uo_out.value):08b}"
    back = await link.transaction([0] * 4)
    assert back == [0, 0, 0, 0], f"an idle link reads 0x00, got {back}"
    await link.send([0xF7, 0x09, 0, 0])
    await link.quiet()
    dut._log.info(f"link events {link.events}")
    assert link.events and (link.events[0] & 2), f"an invalid instruction (SYMSET with a tail of 9) should give cmd_error, got {link.events}"
    # SPI loopback from chain A to chain B, programmed and read back over the quad-SPI link.
    dut.loop_select.value = 1
    link.events = []
    link.channel = 1
    await link.send(link.order(1) + link.line(0, 0) + link.clock(SYNC, 0, 2, 0) + link.start(0, 0, 0, 0, 6) + link.main(16, 0, 0, 0, 0) + link.run(0))
    link.channel = 0
    await link.send(link.order(1) + link.line(0, 0) + link.clock(GENERATE, 4, 2, 0, 0) + link.out(3, 0) + link.start(0, 0, 0, 1) + link.main(16, 1) + link.data(8, 0xA5) + link.data(8, 0x3C) + link.run(0))
    await ClockCycles(dut.clk, 400)
    await link.quiet()
    dut._log.info(f"B read {link.got[1]}, status A {link.status[0]}, B {link.status[1]}")
    assert link.got[1] == [(8, 0xA5), (8, 0x3C)], f"channel B read {link.got[1]}"
    assert link.status[0] == [1], f"channel A status {link.status[0]}"
    assert link.status[1] == [1], f"channel B status {link.status[1]}"


@cocotb.test()
async def test_qspi_cut_short(dut):
    """CS_n raised half-way through a byte: the chip drops the half instruction byte and resends the half-read result byte."""
    link = await power_on_qspi(dut)
    await link.send([0xF7, 0x09, 0, 0])
    await ClockCycles(dut.clk, 100)
    # Read only the high nibble of the first result byte, then raise CS_n.
    link.pins(0, 0, 0)
    await ClockCycles(dut.clk, 6)
    link.pins(0, 0, 0)
    await ClockCycles(dut.clk, Q_HALF)
    first_hi = int(dut.uo_out.value) & 15
    link.pins(1, 0, 0)
    await ClockCycles(dut.clk, Q_HALF)
    link.pins(0, 0, 0)
    await ClockCycles(dut.clk, Q_HALF)
    link.pins(0, 1, 0)
    await ClockCycles(dut.clk, 6)
    assert first_hi == 0xC, f"the event message starts 0xC0, read high nibble {first_hi:X}"
    await link.quiet()
    assert link.events and (link.events[0] & 2), f"the cut-short message must be resent whole, got events {link.events}"


def manchester_decode(samples, clk_ns=20.0, bit_ns=100.0):
    """Software 10BASE-T receiver: levels sampled every clock -> frame bytes after the SFD (None if no SFD)."""
    edges = [(i * clk_ns, v) for i, (p, v) in enumerate(zip([0] + samples, samples)) if v != p]
    if not edges:
        return None
    bits, tm = [edges[0][1]], edges[0][0]
    for t, v in edges[1:]:
        dt = t - tm
        if dt < 0.75 * bit_ns:
            continue  # a boundary edge
        if dt > 1.25 * bit_ns:
            break     # TP_IDL
        bits.append(v)
        tm = t
    for i in range(8, len(bits) + 1):
        if sum(b << k for k, b in enumerate(bits[i - 8:i])) == 0xD5:
            rest = bits[i:]
            return [sum(b << k for k, b in enumerate(rest[j:j + 8])) for j in range(0, len(rest) - 7, 8)]
    return None


async def manchester_sender(dut, pin, wire, jitter_ns=5):
    """Drives a 10BASE-T frame (preamble, SFD, frame) on ext_in[pin], each edge moved by up to +-jitter_ns, then TP_IDL."""
    import random
    rnd = random.Random(3)

    def level(v):
        e = int(dut.ext_in.value)
        dut.ext_in.value = (e | (1 << pin)) if v else (e & ~(1 << pin))

    t_last = 0.0
    events = []
    for i, byte in enumerate(wire):
        for k in range(8):
            b = (byte >> k) & 1
            s = (i * 8 + k) * 100.0
            events.append((s + rnd.uniform(-jitter_ns, jitter_ns), 1 - b))
            events.append((s + 50 + rnd.uniform(-jitter_ns, jitter_ns), b))
    end = len(wire) * 800.0
    events += [(end + 10, 1), (end + 260, 0)]
    for t, v in events:
        t = round(max(t, t_last + 1), 0)
        await Timer(int(t - t_last), unit="ns")
        t_last = t
        level(v)


@cocotb.test()
async def test_ethernet_arp_reply(dut):
    """v0.7.5: an ARP request arrives on uio[6] (chain B decodes it); the host builds the reply with the host library and
    chain A sends it as 10BASE-T on uio[0] (complement on its pair pin). The reply is decoded in software and checked."""
    link = await power_on_qspi(dut)
    dut.ext_in.value = int(dut.ext_in.value) & ~(1 << 6)
    my_mac, my_ip = [0x02, 0x50, 0x72, 0x6F, 0x45, 0x6D], [192, 168, 1, 50]
    pc_mac, pc_ip = [0x00, 0x1B, 0x21, 0x3A, 0x4F, 0x5C], [192, 168, 1, 10]
    await link.send(ph.eth_rx_setup(1, pin=6))
    await link.send(ph.eth_tx_setup(0, pin=0))
    request = ph.eth_fcs([0xFF] * 6 + pc_mac + [0x08, 0x06, 0x00, 0x01, 0x08, 0x00, 0x06, 0x04, 0x00, 0x01]
                         + pc_mac + pc_ip + [0] * 6 + my_ip)
    await manchester_sender(dut, 6, [0x55] * 7 + [0xD5] + request)
    await ClockCycles(dut.clk, 200)
    await link.quiet()
    got = [v for (n, v) in link.got[1] if n == 8]
    dut._log.info(f"chain B read {len(got)} bytes, status {link.status[1]}")
    assert got == request and ph.eth_fcs_ok(got), "the ARP request must arrive whole with a good FCS"
    assert link.status[1] == [1], f"chain B status {link.status[1]}"
    reply = ph.arp_reply(got, my_mac, my_ip)
    assert reply is not None and len(reply) == 64
    samples = []

    async def capture():
        while True:
            await RisingEdge(dut.clk)
            oe, o = int(dut.uio_oe.value), int(dut.uio_out.value)
            samples.append(o & 1 if oe & 1 else 0)

    cap = cocotb.start_soon(capture())
    first, rest = ph.eth_tx_frame(0, reply)
    await link.send_flow(first)
    await link.send_flow(rest)
    await ClockCycles(dut.clk, 3200)
    await link.quiet()
    cap.cancel()
    decoded = manchester_decode(samples)
    dut._log.info(f"reply decoded from uio[0]: {len(decoded or [])} bytes, status A {link.status[0]}")
    assert decoded == reply, "the reply on uio[0] must decode to the frame the host built"
    assert ph.eth_fcs_ok(decoded) and decoded[21] == 2 and decoded[0:6] == pc_mac and decoded[22:28] == my_mac
    assert link.status[0] == [1], f"chain A status {link.status[0]}"


@cocotb.test()
async def test_uart_to_spi_bridge(dut):
    """v0.7.6: chain A receives UART on uio[6] with OUT FWD set; chain B sends each byte on as SPI (data uio[3], SCK uio[5],
    CS uo_out[7]) with no host relaying. The host sees chain A's statuses and none of its data."""
    link = await power_on_qspi(dut)
    div = 50
    await link.send(ph.halt(1) + ph.clear(1) + ph.order(1, 1) + ph.line(1, 0, 0) + ph.clock(1, ph.GENERATE, 4, pin=1)
                    + ph.out(1, 3) + ph.start(1, 0, 0, 0, 1) + ph.main(1, 8, 1) + ph.run(1))
    await link.send(ph.halt(0) + ph.clear(0) + ph.order(0, 0) + ph.line(0, 0, 6) + ph.clock(0, ph.ASYNC, div)
                    + ph.out(0, 0, fwd=1) + ph.start(0, 0x00, 1, 0, 0, pin=6) + ph.main(0, 8, 0, pin=6) + ph.run(0))
    sent = [0x3C, 0xA5, 0x00, 0xFF, 0x5A, 0x81]
    got, bits = [], []

    async def spi_monitor():
        prev = 0
        while True:
            await RisingEdge(dut.clk)
            sck = (int(dut.uio_out.value) >> 5) & 1
            cs = (int(dut.uo_out.value) >> 7) & 1
            if not cs and sck and not prev:
                bits.append((int(dut.uio_out.value) >> 3) & 1)
                if len(bits) == 8:
                    got.append(sum(b << (7 - k) for k, b in enumerate(bits)))
                    bits.clear()
            prev = sck

    def level(v):
        e = int(dut.ext_in.value)
        dut.ext_in.value = (e | (1 << 6)) if v else (e & ~(1 << 6))

    mon = cocotb.start_soon(spi_monitor())
    level(1)
    await ClockCycles(dut.clk, 200)
    for b in sent:
        for v in [0] + [(b >> k) & 1 for k in range(8)] + [1, 1]:
            level(v)
            await ClockCycles(dut.clk, div)
    await ClockCycles(dut.clk, 2000)
    await link.quiet()
    mon.cancel()
    dut._log.info(f"SPI out of chain B: {[hex(x) for x in got]}; chain A data to host {link.got[0]}, status {link.status[0]}")
    assert got == sent, "every UART byte must come out of chain B as an SPI byte, in order"
    assert not [v for (n, v) in link.got[0] if n == 8], "forwarded data must not also go to the host"
    assert link.status[0] == [1] * len(sent), f"chain A statuses {link.status[0]}"


# Example programs (host/examples/*.pasm): assembled here, sent through the pins, and decoded from the pads.
EXAMPLES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "host", "examples")


def example(name):
    return proem_asm.assemble_file(os.path.join(EXAMPLES, name + ".pasm"))


async def record(dut, out):
    """One (uio_out, uio_oe, uo_out) sample per clock."""
    while True:
        await RisingEdge(dut.clk)
        out.append((int(dut.uio_out.value), int(dut.uio_oe.value), int(dut.uo_out.value)))


async def run_example(dut, link, name, clocks):
    """Send an example, record the pads for a number of clocks after it, then stop both channels."""
    program = example(name)
    trace = []
    task = cocotb.start_soon(record(dut, trace))
    await link.send(program)
    await ClockCycles(dut.clk, clocks)
    task.cancel()
    await link.quiet()
    status = [list(link.status[0]), list(link.status[1])]
    got = [list(link.got[0]), list(link.got[1])]
    await link.send(ph.halt(0) + ph.clear(0) + ph.halt(1) + ph.clear(1))
    await ClockCycles(dut.clk, 200)
    await link.quiet()
    link.status, link.got = [[], []], [[], []]
    return trace, got, status


def pack(bits, msb):
    return [sum(b << (7 - k if msb else k) for k, b in enumerate(bits[i:i + 8])) for i in range(0, len(bits) - 7, 8)]


def sample_bits(levels, first, div, n):
    return [levels[first + div * k + div // 2] for k in range(n)]


def destuff(bits, n, any_level):
    """Remove the bit after every n equal bits (n ones when any_level is off), checking that it is the opposite one."""
    out, wire = [], []
    for b in bits:
        last = wire[-n:]
        due = len(last) == n and len(set(last)) == 1 and (any_level or last[0] == 1)
        wire.append(b)
        if due:
            assert b != last[0], "stuff bit missing"
        else:
            out.append(b)
    return out


@cocotb.test()
async def test_assembled_examples_transmit(dut):
    link = await power_on(dut)

    trace, _, status = await run_example(dut, link, "uart_tx", 14000)
    line = [o & 1 if oe & 1 else 1 for o, oe, _ in trace]
    text, i = [], 0
    while i + 4340 < len(line):
        if line[i] == 0:
            bits = sample_bits(line, i, 434, 10)
            assert bits[0] == 0 and bits[9] == 1, "start or stop bit"
            text += pack(bits[1:9], 0)
            i += 4340 - 217
        i += 1
    assert bytes(text) == b"Hi!" and status[0] == [1, 1, 1], f"uart_tx: {text} {status}"

    trace, _, status = await run_example(dut, link, "spi_controller", 600)
    bits = [b[0] & 1 for a, b in zip(trace, trace[1:]) if not (a[0] >> 2) & 1 and (b[0] >> 2) & 1 and not (b[2] >> 6) & 1]
    assert pack(bits, 1) == [0xA5, 0x3C] and len(bits) == 16 and status[0] == [1], f"spi_controller: {bits} {status}"

    trace, _, status = await run_example(dut, link, "ws2812", 5000)
    line = [o & oe & 1 for o, oe, _ in trace]
    rises = [k for k in range(1, len(line)) if line[k] and not line[k - 1]]
    widths = [line.index(0, k) - k for k in rises]
    assert set(widths) == {20, 40}, f"ws2812 pulse widths {set(widths)}"
    assert pack([int(w == 40) for w in widths], 1) == [0x00, 0xFF, 0x00] and status[0] == [1], f"ws2812: {widths}"

    trace, _, status = await run_example(dut, link, "ws2812_symbols", 4000)
    line = [o & oe & 1 for o, oe, _ in trace]
    rises = [k for k in range(1, len(line)) if line[k] and not line[k - 1]]
    widths = [line.index(0, k) - k for k in rises]
    assert set(widths) == {20, 40} and {b - a for a, b in zip(rises, rises[1:])} == {60}, f"ws2812_symbols pulse widths {set(widths)}"
    assert pack([int(w == 40) for w in widths], 1) == [0x00, 0xFF, 0x00] and status[0] == [1], f"ws2812_symbols: {widths}"

    trace, _, status = await run_example(dut, link, "usb_ls_tx", 3500)
    first = next(k for k, s in enumerate(trace) if (s[1] >> 3) & 1)
    pairs = []
    for k in range(first + 16, len(trace), 33):
        if not (trace[k][1] >> 3) & 1:
            break
        pairs.append(((trace[k][0] >> 3) & 1, (trace[k][0] >> 4) & 1))
    end = pairs.index((0, 0))
    assert pairs[end:end + 3] == [(0, 0), (0, 0), (0, 1)], f"USB end of packet {pairs[end:]}"
    level, bits = 0, []
    for dp, dm in pairs[:end]:
        assert dp != dm
        bits.append(int(dp == level))
        level = dp
    sent = destuff(bits, 6, False)
    assert pack(sent, 0)[:6] == [0x80, 0x4B, 0xFF, 0xFF, 0x7E, 0x00] and len(sent) == 64, f"usb_ls_tx: {pack(sent, 0)}"
    assert ph.crc_wire(sent[16:], 16, 0x8005, 1) == 0x800D and status[1] == [1], "USB CRC-16 residue"

    trace, _, status = await run_example(dut, link, "can_tx", 3500)
    line = [0 if oe & 1 and not o & 1 else 1 for o, oe, _ in trace]
    first = line.index(0)
    raw, sent = [], []
    for k in range(60):  # start of frame, 26 bits, CRC-15 = 42 bits before stuffing
        raw.append(line[first + 50 * k + 25])
        sent = destuff(raw, 5, True)
        if len(sent) == 42:
            break
    want = [0] + [(0x123 >> k) & 1 for k in range(10, -1, -1)] + [0, 0, 0, 0, 0, 0, 1] + [(0x5A >> k) & 1 for k in range(7, -1, -1)]
    assert sent[:27] == want, f"can_tx: {sent}"
    assert ph.crc_wire(sent, 15, 0x4599) == 0 and status[0] == [1], f"CAN CRC-15, status {status}"


@cocotb.test()
async def test_assembled_examples_receive(dut):
    link = await power_on(dut)

    async def uart_in(text, div):
        for c in text:
            for v in [0] + [(c >> k) & 1 for k in range(8)] + [1]:
                dut.ext_in.value = 0xFF if v else 0xFB
                await ClockCycles(dut.clk, div)

    dut.ext_in.value = 0xFF
    program = example("uart_rx")
    await link.send(program)
    await ClockCycles(dut.clk, 500)
    await uart_in(b"ok", 434)
    await ClockCycles(dut.clk, 500)
    await link.quiet()
    assert link.got[0] == [(8, 0x6F), (1, 1), (8, 0x6B), (1, 1)] and link.status[0] == [1, 1], f"uart_rx: {link.got[0]}"
    link.status, link.got = [[], []], [[], []]

    trace = []
    await link.send(example("uart_to_spi"))
    task = cocotb.start_soon(record(dut, trace))
    await uart_in(b"SPI", 434)
    await ClockCycles(dut.clk, 1000)
    task.cancel()
    await link.quiet()
    bits = [(b[0] >> 3) & 1 for a, b in zip(trace, trace[1:]) if not (a[0] >> 5) & 1 and (b[0] >> 5) & 1 and not (b[2] >> 7) & 1]
    assert bytes(pack(bits, 1)) == b"SPI", f"uart_to_spi: {pack(bits, 1)}"
    assert not link.got[0] and link.status[0] == [1, 1, 1], f"the host sees statuses only: {link.got[0]} {link.status[0]}"
    await link.send(ph.halt(0) + ph.clear(0) + ph.halt(1) + ph.clear(1))
    await ClockCycles(dut.clk, 200)
    await link.quiet()
    link.status, link.got = [[], []], [[], []]

    # An I2C register device at 0x48 on SDA uio[0] and SCL uio[2]: records what it is sent, answers reads with 0xC3, 0x19.
    seen = []

    async def device():
        reply, sda_low = [0xC3, 0x19], False
        prev = (1, 1)
        bits, sending, count = [], None, -1
        while True:
            await RisingEdge(dut.clk)
            o, oe = int(dut.uio_out.value), int(dut.uio_oe.value)
            scl = 0 if (oe >> 2) & 1 and not (o >> 2) & 1 else 1
            sda = 0 if (oe & 1 and not o & 1) or sda_low else 1
            if scl and prev[1] and sda != prev[0]:
                seen.append("P" if sda else "S")
                bits, sending, count = [], None, -1
            elif scl and not prev[1]:
                bits.append(sda)
                if len(bits) == 8 and sending is None:
                    seen.append(pack(bits, 1)[0])
                if len(bits) == 9:
                    if sending is None:
                        if seen[-1] == 0x91:
                            sending, count = list(reply), 0
                    else:
                        seen.append("N" if sda else "A")
                        sending = None if sda else sending[1:]
                        count = 0
                    bits = []
            elif not scl and prev[1]:
                if sending:
                    sda_low = len(bits) < 8 and not (sending[0] >> (7 - len(bits))) & 1
                else:
                    sda_low = len(bits) == 8 and seen[-1] in (0x90, 0x05, 0x91)
                dut.ext_in.value = 0xFE if sda_low else 0xFF
            prev = (sda, scl)

    task = cocotb.start_soon(device())
    await link.send(example("i2c_register"))
    await ClockCycles(dut.clk, 30000)
    await link.quiet()
    task.cancel()
    dut._log.info(f"I2C device saw {seen}; host got {link.got[0]}, status {link.status[0]}")
    assert seen == ["S", 0x90, 0x05, "S", 0x91, "A", "N", "P"], f"i2c_register: device saw {seen}"
    assert [v for n, v in link.got[0] if n == 8] == [0xC3, 0x19] and link.status[0] == [1], f"i2c_register: {link.got[0]} {link.status[0]}"


@cocotb.test()
async def test_programmable_codes(dut):
    """Three line codes that only exist as tables, chain B to chain A through the pads: B sends, A reads the bytes back."""
    link = await power_on(dut)
    data = [0x3C, 0xA7, 0x00, 0xFF]
    for name in ("bmc", "miller", "ppm4"):
        link.got[0].clear()
        link.status[0].clear()
        await link.send(ph.halt(0) + ph.clear(0) + pc.setup(0, name, receive=True) + ph.line(0, 0, 3) + ph.clock(0, ph.ASYNC, 8)
                        + ph.start(0, 0xA7, 8, 0, 0, pin=3) + ph.main(0, 32, 0, pin=3))
        await link.send(ph.halt(1) + ph.clear(1) + pc.setup(1, name, send=True, raw=1, tail="10") + ph.line(1, 0, 3) + ph.clock(1, ph.ASYNC, 8)
                        + ph.out(1, 3) + ph.start(1, 0xA7, 8, 0, 1) + ph.main(1, 32, 1) + [b for d in data for b in ph.data(1, 8, d)])
        await link.send(ph.run(0) + ph.run(1, 2))
        await link.quiet()
        await ClockCycles(dut.clk, 8 * 400)
        await link.quiet()
        assert link.got[0] == [(8, d) for d in data] and link.status[0] == [1], f"{name}: {link.got[0]} {link.status[0]}"
