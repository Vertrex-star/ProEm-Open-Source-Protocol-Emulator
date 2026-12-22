# =============================================================================
# Project: ProEm - Open Source Protocol Emulator
# File: host/proem_asm.py
# Type: Host tool (assembler: turns a .pasm text program into ISA instruction bytes)
# Author: Paul Vincent Bezzina
# Language: Python
# Description: One instruction per line, one line per instruction: nothing is added or reordered. The bytes come from
# proem_host.py's builders, so the assembler, the library and the tests share one encoding. proem_disasm.py is the reverse.
# =============================================================================
#
#   python3 proem_asm.py examples/uart_tx.pasm             listing: bytes and meaning, side by side
#   python3 proem_asm.py examples/uart_tx.pasm --hex       bytes as hex text
#   python3 proem_asm.py examples/uart_tx.pasm -o tx.bin   bytes to a file, ready to send to the chip
#
#   import proem_asm; link.send(proem_asm.assemble_file("examples/uart_tx.pasm"))
#
# The language is described in host/README.md.

import argparse
import shlex
import sys

import proem_host as ph


class AsmError(Exception):
    pass


CODES = {"nrz": 0, "nrzi": 1, "nrzi_pair": 2, "manchester": 3, "thomas": 4}
SOURCES = {"sync": ph.SYNC, "async": ph.ASYNC, "generate": ph.GENERATE, "recover": ph.RECOVER}
EDGES = {"rising": 0, "falling": 1, "both": 2}
END_TICKS = {"bit": 0, "clock": 1, "middle": 2}
DRIVES = {"off": 0, "sending": 1, "open_drain": 2, "always": 3}
GROUPS = {"always": 0, "on_read": 1, "on_write": 2}
ACTIONS = {"keep": 0, "read": 1, "write": 2, "abort": 3}
MODES = {"": 0, "read": 1, "write": 2}
REPLIES = {"off": ph.REPLY_OFF, "good": ph.REPLY_GOOD, "bad": ph.REPLY_BAD, "always": ph.REPLY_ALWAYS}


class Args:
    """The words after a mnemonic: plain words, and key=value pairs. Every one must be used, so a typo is an error."""

    def __init__(self, words):
        self.words = [w for w in words if "=" not in w]
        self.keys = {}
        for w in words:
            if "=" in w:
                k, v = w.split("=", 1)
                if k in self.keys:
                    raise AsmError(f"{k}= given twice")
                self.keys[k] = v

    def take(self, what):
        if not self.words:
            raise AsmError(f"missing {what}")
        return self.words.pop(0)

    def choice(self, table, what):
        w = self.take(what)
        if w not in table:
            raise AsmError(f"{what} must be one of {', '.join(k for k in table if k)}, not '{w}'")
        return table[w]

    def flag(self, name):
        if name in self.words:
            self.words.remove(name)
            return 1
        return 0

    def key(self, name, low, high, default=None):
        if name not in self.keys:
            if default is None:
                raise AsmError(f"missing {name}=")
            return default
        return number(self.keys.pop(name), low, high, name)

    def key_choice(self, name, table, default=None):
        if name not in self.keys:
            if default is None:
                raise AsmError(f"missing {name}=")
            return default
        v = self.keys.pop(name)
        if v not in table:
            raise AsmError(f"{name}= must be one of {', '.join(k for k in table if k)}, not '{v}'")
        return table[v]

    def done(self):
        left = self.words + [f"{k}={v}" for k, v in self.keys.items()]
        if left:
            raise AsmError(f"not understood here: {' '.join(left)}")


def number(text, low, high, what):
    try:
        v = int(text.replace("_", ""), 0)
    except ValueError:
        raise AsmError(f"{what}: '{text}' is not a number (use 12, 0x0C or 0b1100)") from None
    if not low <= v <= high:
        raise AsmError(f"{what} must be {low} to {high}, not {text}")
    return v


# One function per mnemonic: (channel, Args) -> bytes.


def _order(ch, a):
    return ph.order(ch, a.choice({"lsb": 0, "msb": 1}, "bit order"))


def _line(ch, a):
    code = a.choice(CODES, "line code")
    pin = a.key("pin", 0, 7)
    other = a.key("pair_pin", 0, 7) if code == 2 else a.key("pair_pin", 0, 7, 0)
    stuff = a.key("stuff", 1, 15, 0)
    return ph.line(ch, code, pin, stuff, other, inv=a.flag("invert"), sany=a.flag("any"), boundary=a.flag("boundary"))


def _clock(ch, a):
    src = a.choice(SOURCES, "clock source")
    half = 2 if src == ph.GENERATE else 1
    if src == ph.SYNC:
        div = 0
    elif "rate" in a.keys:
        div = round(ph.CLOCK_HZ / (half * a.key("rate", 1, ph.CLOCK_HZ)))
        if not 1 <= div <= 0x3FFFFF:
            raise AsmError("rate= is out of range")
    else:
        div = a.key("div", 1, 0x3FFFFF)
    return ph.clock(ch, src, div, a.key("pin", 0, 7, 0), a.key_choice("edge", EDGES, 0), a.flag("idle_high"),
                    a.key_choice("end_tick", END_TICKS, 0))


def _out(ch, a):
    drive = a.choice(DRIVES, "drive mode")
    return ph.out(ch, drive, idle=a.flag("idle_high"), pair=a.flag("pair"), eop=a.flag("eop"), i2c=a.flag("i2c"),
                  cshigh=a.flag("select_high"), fwd=a.flag("forward"))


def _start(ch, a):
    wr = a.choice({"read": 0, "write": 1}, "direction")
    bits = a.key("bits", 0, 8)
    value = number(a.take("value"), 0, 255, "value") if bits else 0
    return ph.start(ch, value, bits, a.flag("capture"), wr, a.key("pin", 0, 7, 0))


def _hdr(ch, a):
    n = number(a.take("header number"), 1, 6, "header number")
    wr = a.choice({"read": 0, "write": 1}, "direction")
    any_value = a.flag("any")
    value = 0 if any_value else number(a.take("value"), 0, 255, "value")
    group = 0
    for name, g in GROUPS.items():
        if a.flag(name):
            group = g
    return ph.hdr(ch, n, value, a.key("bits", 1, 8), a.flag("capture"), wr, group, a.flag("restart"), any_value, a.flag("seek"))


def _main(ch, a):
    direction = a.choice({"read": 0, "write": 1, "follow": 2}, "direction")
    until = a.flag("until_end")
    bits = a.key("bits", 0, 65535, 0 if until else None)
    return ph.main(ch, bits, direction, until, a.flag("ack"), a.key("pin", 0, 7, 0), a.flag("restart"))


def _end(ch, a):
    pattern = number(a.take("pattern"), 0, 0xFFFF, "pattern")
    pair = int("pair_pin" in a.keys)
    return ph.end(ch, a.key("bits", 1, 16), a.key("pin", 0, 7), pattern, pair, a.flag("invert"), a.flag("error"),
                  a.key("pair_pin", 0, 7, 0))


def _wdog(ch, a):
    return ph.wdog(ch, number(a.take("limit"), 0, 65535, "limit"))


def _run(ch, a):
    return ph.run(ch, MODES[""] if not a.words else a.choice(MODES, "run mode"))


def _link(ch, a):
    if "rate" in a.keys:
        div = round(ph.CLOCK_HZ / a.key("rate", 763, ph.CLOCK_HZ // 4))
    else:
        div = a.key("div", 0, 65535)
    return [0xE0, div >> 8, div & 0xFF]


def _data(ch, a):
    # Each word is a byte, value:bits for a shorter entry, or "text" (one 8-bit entry per character).
    out = []
    if not a.words:
        raise AsmError("missing data")
    while a.words:
        w = a.take("data")
        if w[0] == '"':
            for c in w[1:].encode():
                out += ph.data(ch, 8, c)
            continue
        value, _, bits = w.partition(":")
        n = number(bits, 1, 8, "entry length") if bits else 8
        out += ph.data(ch, n, number(value, 0, (1 << n) - 1, "data"))
    return out


def _branch(ch, a):
    rule = number(a.take("rule number"), 0, 1, "rule number")
    kind = a.take("what to watch: start, hdr1 to hdr6, mismatch, crc or off")
    if kind == "off":
        return ph.branch(ch, rule, 0, 0, 0, 0)
    hit = a.key_choice("hit", ACTIONS)
    if kind == "mismatch":
        return ph.branch(ch, rule, hit, 0, 1, 0)
    if kind == "crc":
        return ph.branch(ch, rule, hit, a.key_choice("miss", ACTIONS, 0), 1, 1)
    return ph.branch(ch, rule, hit, a.key_choice("miss", ACTIONS, 0), 0, field(kind), a.key("mask", 0, 255, 255), a.key("value", 0, 255))


def field(name):
    if name == "start":
        return 0
    if name[:3] == "hdr" and name[3:] in ("1", "2", "3", "4", "5", "6"):
        return int(name[3:])
    raise AsmError(f"'{name}' is not start or hdr1 to hdr6")


def _crc_a(ch, a):
    width = a.key("bits", 1, 16)
    poly = a.key("poly", 1, 0xFFFF)
    start = a.keys.pop("from", "main")
    return ph.crc_a(ch, width, poly, ph.CRC_FROM_MAIN if start == "main" else field(start), a.flag("ones"))


def _crc_b(ch, a):
    if a.flag("off"):
        return ph.crc_b(ch, on=0)
    return ph.crc_b(ch, 1, a.flag("check"), a.flag("append"), a.flag("invert"), a.key("residue", 0, 0xFFFF, 0),
                    a.flag("bytes"), a.flag("span"))


def _reply(ch, a):
    when = a.choice(REPLIES, "when to reply")
    if when == ph.REPLY_OFF:
        return ph.reply(ch, when, 1, 0)
    pattern = number(a.take("pattern"), 0, 0xFFFF, "pattern")
    return ph.reply(ch, when, a.key("bits", 1, 16), pattern, a.key("gap", 0, 3, 0))


def _level_word(word, what, two_pins):
    if word == "none":
        return ""
    if two_pins and (len(word) > 4 or set(word) - set("0123")):
        raise AsmError(f"{what} '{word}' is not 1 to 4 two-pin levels such as 1203, or none")
    if not two_pins and (len(word) > 8 or set(word) - {"0", "1"}):
        raise AsmError(f"{what} '{word}' is not 1 to 8 levels such as 110, or none (levels 2 and 3 need the word 'two')")
    return word


def _symtx(ch, a):
    state = number(a.take("state"), 0, 7, "state")
    bit = number(a.take("data bit"), 0, 1, "data bit")
    levels, two = a.take("levels"), a.flag("two")
    return ph.symtx(ch, state, bit, _level_word(levels, "levels", two), a.key("next", 0, 7), two)


def _symrx(ch, a):
    def cell(name):
        if name not in a.keys:
            raise AsmError(f"missing {name}=")
        word = a.keys.pop(name)
        if word == "error":
            return 1, "", 0
        nxt, _, bits = word.partition(":")
        if len(bits) > 2 or set(bits) - {"0", "1"}:
            raise AsmError(f"'{bits}' is not one or two data bits")
        return 0, bits, number(nxt, 0, 15, "next state")
    state = number(a.take("state"), 0, 15, "state")
    return ph.symrx(ch, state, cell("low"), cell("high"))


def _symset(ch, a):
    if a.flag("off"):
        return ph.symset(ch)
    two = a.flag("two")
    return ph.symset(ch, a.flag("send"), a.flag("receive"), a.flag("always"), a.key("raw", 0, 7, 0),
                     _level_word(a.keys.pop("tail", "none"), "tail", two), two)


MNEMONICS = {
    "NOP": lambda ch, a: [0x00], "ORDER": _order, "LINE": _line, "CLOCK": _clock, "OUT": _out, "START": _start, "HDR": _hdr,
    "MAIN": _main, "END": _end, "WDOG": _wdog, "RUN": _run, "HALT": lambda ch, a: ph.halt(ch),
    "CLEAR": lambda ch, a: ph.clear(ch), "LINK": _link, "DATA": _data, "BRANCH": _branch, "CRCA": _crc_a, "CRCB": _crc_b,
    "REPLY": _reply, "SYMTX": _symtx, "SYMRX": _symrx, "SYMSET": _symset,
}


def split_line(text):
    """Words of a line; a quoted string becomes one word that starts with a double quote."""
    lexer = shlex.shlex(text, posix=False, punctuation_chars=False)
    lexer.whitespace_split = True
    lexer.quotes = '"'
    lexer.commenters = "#"
    return [w[:-1] if w[0] == '"' else w for w in lexer]


def assemble_lines(source, name="<text>"):
    """[(line number, text, bytes)] for every line that makes bytes. Raises AsmError with file and line."""
    out = []
    channel = None
    for n, text in enumerate(source.splitlines(), 1):
        try:
            words = split_line(text)
            if not words:
                continue
            op = words[0].upper()
            if op == "CHANNEL":
                if len(words) != 2 or words[1].upper() not in ("A", "B"):
                    raise AsmError("CHANNEL needs A or B")
                channel = "AB".index(words[1].upper())
                continue
            if op not in MNEMONICS:
                raise AsmError(f"unknown instruction '{words[0]}'")
            if channel is None and op not in ("NOP", "LINK"):
                raise AsmError("no CHANNEL A or CHANNEL B line before this instruction")
            args = Args(words[1:])
            code = MNEMONICS[op](channel or 0, args)
            args.done()
            out.append((n, text.strip(), [int(b) for b in code]))
        except (AsmError, ValueError) as e:
            raise AsmError(f"{name}:{n}: {e}\n    {text.strip()}") from None
    return out


def assemble(source, name="<text>"):
    """A whole program -> list of instruction bytes."""
    return [b for _, _, code in assemble_lines(source, name) for b in code]


def assemble_file(path):
    with open(path, encoding="utf-8") as f:
        return assemble(f.read(), str(path))


def main():
    parser = argparse.ArgumentParser(description="Assemble a ProEm program.")
    parser.add_argument("source")
    parser.add_argument("--hex", action="store_true", help="print the bytes as hex text")
    parser.add_argument("-o", metavar="FILE", help="write the bytes to a file")
    args = parser.parse_args()
    try:
        program = assemble_file(args.source)
    except (AsmError, OSError) as e:
        sys.exit(f"error: {e}")
    if args.o:
        with open(args.o, "wb") as f:
            f.write(bytes(program))
    if args.hex:
        print(" ".join(f"{b:02X}" for b in program))
    elif not args.o:
        import proem_disasm
        count = len(proem_disasm.split(program))
        print(proem_disasm.disassemble(program))
        print(f"{count} instructions, {len(program)} bytes")


if __name__ == "__main__":
    main()
