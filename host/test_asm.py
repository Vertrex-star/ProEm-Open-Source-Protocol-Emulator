# =============================================================================
# Project: ProEm - Open Source Protocol Emulator
# File: host/test_asm.py
# Type: Test (host tools: assembler, disassembler, examples)
# Author: Paul Vincent Bezzina
# Language: Python
# Description: Assembles every example and compares it with the same program built another way: proem_host.py's builders, or
# the bytes printed in the ISA document. Also checks that mistakes are rejected with the right line. No simulator needed; the
# examples run on the RTL in test/test.py (test_assembled_examples).
# =============================================================================

import glob
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import proem_asm as asm  # noqa: E402
import proem_disasm as dis  # noqa: E402
import proem_host as ph  # noqa: E402


def hx(text):
    return [int(b, 16) for b in text.split()]


def usb_rx_ack():
    return (ph.line(0, 2, 0, 6, 1) + ph.clock(0, ph.RECOVER, 33, etk=2) + ph.out(0, 1, pair=1, eop=1) + ph.start(0, 0x80, 8, 0, 0)
            + ph.hdr(0, 1, 0, 8, 1, 0, any_value=1) + ph.main(0, 0, 0, we=1) + ph.end(0, 2, 0, 3, pair=1, err=1, pin_b=1)
            + ph.crc_a(0, 16, 0x8005, init_ones=1) + ph.crc_b(0, check=1, residue=0x800D)
            + ph.reply(0, ph.REPLY_GOOD, 16, 0xD280, gap=3) + ph.run(0))


EXPECT = {
    # built by the library
    "uart_tx": ph.uart_tx(0, 115200, b"Hi!")[0],
    "ethernet_rx": ph.eth_rx_setup(1, pin=6),
    "usb_ls_rx_ack": usb_rx_ack(),
    "swd_read": ph.halt(0) + [b for b in ph.swd_setup(limit=0)[:-3]] + ph.start(0, 0xA5, 8, 0, 1) + ph.swd_transaction_config() + ph.run(0, 1),
    # printed in docs/protocol_emulator_isa.pdf
    "i2c_target": hx("61 A0 00 00 B0 01 00 00 00 D0 84 10 00 00 00 21 07 00 42 22 41 40 00 23 81 00 00 F0 92 01 01 30 B0 00 40 70"),
    "i2c_register": hx("61 A0 00 00 B0 8A 00 00 FA D0 A4 50 0F A0 10 88 00 90 21 01 00 00 22 88 00 05 23 01 00 00 24 98 80 91 25 11 00 00 30 90 00 10 71"),
}

# (program, line of the mistake, words the message must contain)
MISTAKES = [
    ("CHANNEL A\nLINE nrz pni=0", 2, "missing pin="),
    ("CHANNEL A\nLINE nrz pin=0 sutff=6", 2, "sutff=6"),
    ("CHANNEL A\nLINE nrz pin=9", 2, "0 to 7"),
    ("CHANNEL A\nCLEAR\nHDR 7 read 0 bits=1", 3, "1 to 6"),
    ("CHANNEL A\nHDR 1 read 0 bits=9", 2, "1 to 8"),
    ("CHANNEL A\nDATA 0x100", 2, "0 to 255"),
    ("CHANNEL A\nDATA 4:2", 2, "0 to 3"),
    ("CHANNEL A\nJUMP 3", 2, "unknown instruction"),
    ("RUN", 1, "CHANNEL"),
    ("CHANNEL A\nMAIN read", 2, "bits="),
]


def main():
    bad = 0

    def check(name, ok, detail=""):
        nonlocal bad
        bad += not ok
        print(f"{'PASS' if ok else 'FAIL'}  {name}{'' if ok else '  ' + detail}")

    for path in sorted(glob.glob(os.path.join(HERE, "examples", "*.pasm"))):
        name = os.path.basename(path)[:-5]
        lines = asm.assemble_lines(open(path, encoding="utf-8").read(), path)
        code = [b for _, _, c in lines for b in c]
        instructions = dis.split(code)
        # The disassembler must cut the bytes where the assembler joined them (DATA may put several on one line).
        ends = {sum(len(i) for i in instructions[:k + 1]) for k in range(len(instructions))}
        at, aligned = 0, True
        for _, _, c in lines:
            at += len(c)
            aligned &= at in ends
        check(f"{name}: {len(instructions)} instructions, {len(code)} bytes", aligned and len(code) > 0, "does not disassemble cleanly")
        if name in EXPECT:
            check(f"{name}: same bytes as the {'library' if name not in ('i2c_target', 'i2c_register') else 'ISA document'}",
                  code == EXPECT[name], f"\n  got  {bytes(code).hex(' ')}\n  want {bytes(EXPECT[name]).hex(' ')}")
    for source, line, words in MISTAKES:
        try:
            asm.assemble(source, "x")
            check(f"rejects {source.splitlines()[-1]!r}", False, "accepted")
        except asm.AsmError as e:
            check(f"rejects {source.splitlines()[-1]!r}", str(e).startswith(f"x:{line}:") and words in str(e), str(e))
    text = '# only a comment\nchannel b\ndata "A#1" 5:3 # tail'
    check("text data, comments and lower case", asm.assemble(text) == [0xCF, 0x41, 0xCF, 0x23, 0xCF, 0x31, 0xCA, 0x05], str(asm.assemble(text)))
    check("OUT forward is shown by the disassembler", "other channel" in dis.decode(bytes(ph.out(0, 0, fwd=1))))
    print("ALL PASS" if not bad else f"{bad} FAILED")
    return bad


if __name__ == "__main__":
    sys.exit(1 if main() else 0)
