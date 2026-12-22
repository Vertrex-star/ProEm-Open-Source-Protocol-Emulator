# =============================================================================
# Project: ProEm - Open Source Protocol Emulator
# File: host/proem_codes.py
# Type: Host tool (line codes for the symbol coder, v0.8)
# Author: Paul Vincent Bezzina
# Language: Python
# Description: A line code is written as what the sender does: for each state and data bit, the line levels to send and the next
# state. compile_code() checks that it fits the chip and works out the receive table from it, so only the sender is described.
# =============================================================================
#
#   python3 proem_codes.py                    every built-in code, with the table sizes it needs
#   python3 proem_codes.py ws2812             its tables as assembler lines
#   python3 proem_codes.py --header           sim/symbol_codes.h, for the pin-level test
#
#   import proem_codes as pc
#   program = pc.setup(0, "bmc", send=True) + ...            a built-in code
#   MINE = {(0, 0): ("1100", 0), (0, 1): ("10", 0)}          a new one: a 0 is sent as 1100, a 1 as 10
#   program = pc.setup(0, MINE, send=True, receive=True)
#
# A code whose levels include 2 or 3 is a two-pin code: the level is 1 for the data pin (LINE pin=) plus 2 for the pair pin
# (LINE pair=). Three or four voltages are made from the two pins outside the chip, and OUT needs the word pair.
#
# CLOCK's DIV is then the length of one line level, not of one data bit. LINE stays on nrz with no stuffing.

import itertools
import random
import sys

import proem_host as ph

TX_STATES, RX_STATES, MAX_LEVELS = 8, 16, 8
TWO_PIN_RX_STATES, TWO_PIN_MAX_LEVELS = 8, 4

CODES = {
    # name: (what it is, {(state, bit): (levels, next state)})
    "manchester": ("Manchester, 802.3 sense (10BASE-T, RC5 infrared)", {(0, 0): ("10", 0), (0, 1): ("01", 0)}),
    "manchester_thomas": ("Manchester, G. E. Thomas sense (MIL-STD-1553)", {(0, 0): ("01", 0), (0, 1): ("10", 0)}),
    "diff_manchester": ("Differential Manchester (Token Ring)", {(0, 0): ("10", 0), (0, 1): ("01", 1), (1, 0): ("01", 1), (1, 1): ("10", 0)}),
    "bmc": ("Biphase mark (S/PDIF, AES3, USB-C power delivery)", {(0, 0): ("11", 1), (0, 1): ("10", 0), (1, 0): ("00", 0), (1, 1): ("01", 1)}),
    "fm0": ("FM0, biphase space (UHF RFID tags, LocalTalk)", {(0, 1): ("11", 1), (0, 0): ("10", 0), (1, 1): ("00", 0), (1, 0): ("01", 1)}),
    "miller": ("Miller, the same as MFM (NFC, floppy disks)", {(0, 1): ("01", 3), (0, 0): ("11", 1), (1, 1): ("10", 2), (1, 0): ("00", 0),
                                                                (3, 1): ("10", 2), (3, 0): ("11", 1), (2, 1): ("01", 3), (2, 0): ("00", 0)}),
    "modified_miller": ("Modified Miller (ISO 14443-A reader to card)", {(0, 0): ("0111", 0), (0, 1): ("1101", 1), (1, 0): ("1111", 0), (1, 1): ("1101", 1)}),
    "cmi": ("Coded mark inversion (140 Mbit/s telecom)", {(0, 0): ("01", 0), (0, 1): ("11", 1), (1, 0): ("01", 1), (1, 1): ("00", 0)}),
    "nrzi_mark": ("NRZI, change on 1", {(0, 0): ("0", 0), (0, 1): ("1", 1), (1, 0): ("1", 1), (1, 1): ("0", 0)}),
    "nrzi_space": ("NRZI, change on 0 (USB without its stuffing)", {(0, 0): ("1", 1), (0, 1): ("0", 0), (1, 0): ("0", 0), (1, 1): ("1", 1)}),
    "rz": ("Return to zero", {(0, 0): ("00", 0), (0, 1): ("10", 0)}),
    "ws2812": ("WS2812 LED strip", {(0, 0): ("100", 0), (0, 1): ("110", 0)}),
    "dshot": ("DShot motor controllers", {(0, 0): ("11100000", 0), (0, 1): ("11111100", 0)}),
    "nec_ir": ("Pulse distance (NEC infrared); leader raw, tail 1", {(0, 0): ("10", 0), (0, 1): ("1000", 0)}),
    "sony_ir": ("Pulse width (Sony SIRC infrared), sent as mark then space", {(0, 0): ("10", 0), (0, 1): ("110", 0)}),
    "dcc": ("DCC (model railways)", {(0, 0): ("1100", 0), (0, 1): ("10", 0)}),
    "pie": ("Pulse interval (UHF RFID reader to tag)", {(0, 0): ("10", 0), (0, 1): ("1110", 0)}),
    "onewire_write": ("1-Wire write slots, for an open-drain line", {(0, 0): ("00000001", 0), (0, 1): ("01111111", 0)}),
    "ppm4": ("Pulse position, 1 of 4: two bits per symbol (ISO 15693)", {(0, 0): ("", 1), (0, 1): ("", 2),
                                                                         (1, 0): ("10111111", 0), (2, 0): ("11101111", 0), (1, 1): ("11111011", 0), (2, 1): ("11111110", 0)}),
    # Two pins. 0 is both low, 1 the data pin high, 2 the pair pin high, 3 both high.
    "ami": ("AMI, three levels (T1/E1 before zero substitution): 1 is +, 2 is -", {(0, 0): ("0", 0), (0, 1): ("1", 1), (1, 0): ("0", 1), (1, 1): ("2", 0)}),
    "pseudo_ternary": ("Pseudo-ternary, three levels (ISDN S/T bus)", {(0, 1): ("0", 0), (0, 0): ("1", 1), (1, 1): ("0", 1), (1, 0): ("2", 0)}),
    "arinc429": ("Bipolar return to zero, three levels (ARINC 429 avionics)", {(0, 0): ("20", 0), (0, 1): ("10", 0)}),
    "mlt3": ("MLT-3, three levels (the code of 100BASE-TX, not its speed)", {(0, 0): ("0", 0), (0, 1): ("1", 1), (1, 0): ("1", 1), (1, 1): ("0", 2),
                                                                              (2, 0): ("0", 2), (2, 1): ("2", 3), (3, 0): ("2", 3), (3, 1): ("0", 0)}),
    "duobinary": ("Duobinary with precoding, three levels: 0, 1, 3", {(0, 0): ("0", 0), (0, 1): ("1", 1), (1, 0): ("3", 1), (1, 1): ("1", 0)}),
    "2b1q": ("2B1Q and PAM4 with Gray coding, four levels, two bits each (ISDN U, HDSL)", {(0, 0): ("", 1), (0, 1): ("", 2), (1, 0): ("0", 0), (1, 1): ("1", 0),
                                                                                         (2, 0): ("3", 0), (2, 1): ("2", 0)}),
    "wiegand": ("Wiegand card readers: D0 on the data pin, D1 on the pair pin, idle high", {(0, 0): ("2333", 0), (0, 1): ("1333", 0)}),
    "data_strobe": ("Data and strobe (SpaceWire, FireWire): the strobe changes when the data does not", {
        (0, 0): ("2", 2), (0, 1): ("1", 1), (1, 0): ("0", 0), (1, 1): ("3", 3), (2, 0): ("0", 0), (2, 1): ("3", 3), (3, 0): ("2", 2), (3, 1): ("1", 1)}),
}


class CodeError(Exception):
    pass


def table_of(code):
    if isinstance(code, str):
        if code not in CODES:
            raise CodeError(f"no code named '{code}': there is {', '.join(CODES)}")
        return CODES[code][1]
    return code


def two_pins(code):
    """True for a code that needs the second pin, one with a level 2 or 3."""
    return any(set(levels) & {"2", "3"} for levels, _ in table_of(code).values())


def encode(code, bits, state=0):
    """The line levels for a list of bits, as a string."""
    table, out = table_of(code), ""
    for b in bits:
        levels, state = table[(state, b)]
        out += levels
    return out


def check(table):
    states = {s for s, _ in table} | {n for _, n in table.values()}
    if not states or max(states) >= TX_STATES or min(states) < 0:
        raise CodeError(f"states are numbered 0 to {TX_STATES - 1}, starting from 0")
    for s in states:
        for b in (0, 1):
            if (s, b) not in table:
                raise CodeError(f"state {s} does not say what a {b} sends")
    most, digits = (TWO_PIN_MAX_LEVELS, "0123") if two_pins(table) else (MAX_LEVELS, "01")
    for (s, b), (levels, _) in table.items():
        if len(levels) > most or set(levels) - set(digits):
            raise CodeError(f"state {s}, bit {b}: at most {most} levels, each one of {', '.join(digits)}")


def receive_table(code, idle=None, limit=400):
    """{(state, level): (error, bits, next state)}, computed from the sender's table.

    Follows every position the sender could be in, given the levels so far. A bit comes out as soon as all of them agree on it,
    at most two per level. A level no sender could produce is an error and returns to state 0. idle: a level that state 0 ignores
    when no symbol starts with it, such as the low line between WS2812 frames.
    """
    table = table_of(code)
    check(table)
    alphabet, most = ("0123", TWO_PIN_RX_STATES) if two_pins(table) else ("01", RX_STATES)

    def begin(state, pending, depth=0):
        # every symbol that can start here; a row without levels only adds its bit
        if depth > TX_STATES:
            raise CodeError("a loop of states that sends nothing")
        out = set()
        for b in (0, 1):
            levels, after = table[(state, b)]
            out |= {(levels, 0, after, pending + str(b))} if levels else begin(after, pending + str(b), depth + 1)
        return out

    def settle(positions):
        # The bits every position agrees on. A symbol's own bit counts as known while the symbol is still being received.
        n = 0
        while all(len(p[3]) > n for p in positions) and len({p[3][n] for p in positions}) == 1:
            n += 1
        return n

    start = (frozenset(begin(0, "")), "")
    numbers, todo, rows = {start: 0}, [start], {}
    while todo:
        here = todo.pop(0)
        positions, owed = here
        for level in alphabet:
            after = set()
            for levels, i, nxt, pending in positions:
                if levels[i] == level:
                    after |= {(levels, i + 1, nxt, pending)} if i + 1 < len(levels) else begin(nxt, pending)
            key = (numbers[here], int(level))
            if not after:
                if here == start and idle is not None and int(level) == idle:
                    rows[key] = (0, "", 0)
                else:
                    rows[key] = (1, "", 0)
                continue
            n = settle(after)
            ready = owed + min(after)[3][:n]
            state = (frozenset((a, i, x, p[n:]) for a, i, x, p in after), ready[2:])
            if len(ready) > 4 or any(len(p[3]) > 6 for p in state[0]):
                raise CodeError("bits cannot be told apart soon enough")
            if state not in numbers:
                numbers[state] = len(numbers)
                todo.append(state)
                if len(numbers) > limit:
                    raise CodeError("the receive table does not close")
            rows[key] = (0, ready[:2], numbers[state])
    return fit(rows, range(len(alphabet)), most)


def fit(rows, alphabet, most):
    """Merge states that behave alike; if there are still too many, those that behave alike wherever both are legal."""
    def merge(rows, strict):
        n = max(s for s, _ in rows) + 1
        for a, b in itertools.combinations(range(n), 2):
            parent = list(range(n))

            def find(x):
                while parent[x] != x:
                    x = parent[x]
                return x
            todo, same = [(a, b)], True
            while todo and same:
                x, y = (find(v) for v in todo.pop())
                if x == y:
                    continue
                groups = [[s for s in range(n) if find(s) == r] for r in (x, y)]
                parent[max(x, y)] = min(x, y)
                for level in alphabet:
                    for p, q in itertools.product(*groups):
                        (e1, o1, n1), (e2, o2, n2) = rows[(p, level)], rows[(q, level)]
                        if e1 and e2:
                            continue
                        if e1 or e2:
                            same = same and not strict
                        elif o1 != o2:
                            same = False
                        else:
                            todo.append((n1, n2))
            if same:
                names = [s for s in range(n) if find(s) == s]
                out = {}
                for (s, level), (e, o, x) in sorted(rows.items()):
                    key = (names.index(find(s)), level)
                    if key not in out or out[key][0]:
                        out[key] = (e, o, 0 if e else names.index(find(x)))
                return out
        return None

    while True:
        smaller = merge(rows, True)
        if smaller is None:
            break
        rows = smaller
    while max(s for s, _ in rows) >= most:
        rows = merge(rows, False)
        if rows is None:
            raise CodeError(f"the receive table needs more than {most} states")
    return rows


def compile_code(code, idle=None):
    """(send rows, receive rows): lists of the arguments of symtx() and symrx()."""
    table = table_of(code)
    check(table)
    send = [(s, b, levels, nxt) for (s, b), (levels, nxt) in sorted(table.items())]
    rx = receive_table(table, idle)
    states = max(s for s, _ in rx) + 1
    if two_pins(table):     # state s takes two instructions: pair pin low, then high
        return send, [(2 * s + b, rx[(s, 2 * b)], rx[(s, 2 * b + 1)]) for s in range(states) for b in (0, 1)]
    return send, [(s, rx[(s, 0)], rx[(s, 1)]) for s in range(states)]


def setup(ch, code, send=False, receive=False, always=False, raw=0, tail="", idle=None):
    """Instruction bytes that load a code into a chain and turn it on. CLEAR turns it off again.

    raw: how many entries at the start of a sent frame (START, headers) are levels, not data. tail: levels sent after the last bit.
    always: receive runs all the time and START matches data; otherwise START matches levels and the code starts right after it.
    """
    table = table_of(code)
    check(table)
    out, two = [], two_pins(table)
    if send:
        for s, b, levels, nxt in compile_send(table):
            out += ph.symtx(ch, s, b, levels, nxt, two)
    if receive:
        for s, low, high in compile_code(table, idle)[1]:
            out += ph.symrx(ch, s, low, high)
    return out + ph.symset(ch, send, receive, always, raw, tail, two)


def compile_send(table):
    return [(s, b, levels, nxt) for (s, b), (levels, nxt) in sorted(table.items())]


def decode(rows, levels, stop=False):
    """What the receive table makes of a string of levels: (bits, number of code errors). stop: end at the first error, as a frame does."""
    state, bits, errors = 0, [], 0
    for level in levels:
        error, out, state = rows[(state, int(level))]
        errors += error
        if error and stop:
            break
        bits += [int(b) for b in out]
    return bits, errors


def random_codes(count, seed, digits="01", tail="10"):
    """Random codes that fit the chip and can be read back, for the tests."""
    rng, found = random.Random(seed), []
    while len(found) < count:
        states = rng.randint(1, TX_STATES)
        longest = rng.choice((1, 2, 3, 4, 8) if digits == "01" else (1, 2, 3, 4))
        table = {(s, b): ("".join(rng.choice(digits) for _ in range(rng.randint(1, longest))), rng.randrange(states)) for s in range(states) for b in (0, 1)}
        try:
            rows = receive_table(table)
            if two_pins(table) != (digits != "01"):
                continue
        except CodeError:
            continue
        bits = [rng.randrange(2) for _ in range(300)]
        # The bits must be known once the tail has started, and every state must be used.
        got, _ = decode(rows, encode(table, bits) + tail, True)
        if got[:300] == bits and all(decode(rows, encode(table, bits[:n]) + tail, True)[0][:n] == bits[:n] for n in range(1, 60)):
            used, todo = {0}, [0]
            while todo:
                s = todo.pop()
                for b in (0, 1):
                    if table[(s, b)][1] not in used:
                        used.add(table[(s, b)][1])
                        todo.append(table[(s, b)][1])
            if len(used) == states:
                found.append(table)
    return found


def assembler_lines(code, idle=None):
    send, receive = compile_code(code, idle)

    def cell(row):
        error, bits, nxt = row
        return "error" if error else (f"{nxt}:{bits}" if bits else f"{nxt}")
    two = " two" if two_pins(code) else ""
    lines = [f"SYMTX {s} {b} {levels or 'none'} next={nxt}{two}" for s, b, levels, nxt in send]
    return lines + [f"SYMRX {s} low={cell(low)} high={cell(high)}" for s, low, high in receive]


def main():
    if len(sys.argv) == 1:
        print(f"{'name':19}{'pins':>4}{'send states':>13}{'receive states':>16}  what it is")
        for name, (text, table) in CODES.items():
            send, receive = compile_code(name)
            two = two_pins(name)
            print(f"{name:19}{2 if two else 1:>4}{len({s for s, *_ in send}):>13}{len(receive) // (2 if two else 1):>16}  {text}")
        return
    if sys.argv[1] == "--header":
        print("// Generated by host/proem_codes.py --header: the built-in line codes, for t_symbol.cpp")
        print("struct Code { const char* name; int pins; int states; const char* sends[16]; int next[16]; std::vector<unsigned> tx, rx; };")
        random_set = {f"random {i}": ("", t) for i, t in enumerate(random_codes(60, 8))}
        random_two = {f"random {i}": ("", t) for i, t in enumerate(random_codes(40, 9, "0123", "1000"))}
        one = {n: c for n, c in CODES.items() if not two_pins(n)}
        two = {n: c for n, c in CODES.items() if two_pins(n)}
        for title, codes in (("CODES", one), ("RANDOM", random_set), ("CODES2", two), ("RANDOM2", random_two)):
            print(f"static const std::vector<Code> {title} = {{")
            for name, (_, table) in codes.items():
                rows = [table.get((s, b)) for s in range(TX_STATES) for b in (0, 1)]
                send, receive = compile_code(table)
                tx = [x for row in send for x in ph.symtx(0, *row, two_pins(table))]
                rx = [x for row in receive for x in ph.symrx(0, *row)]
                print(f'  {{"{name}", {2 if two_pins(table) else 1}, {len({s for s, _ in table})}, {{' + ", ".join('"' + (r[0] if r else "") + '"' for r in rows) + "}, {"
                      + ", ".join(str(r[1] if r else 0) for r in rows) + "}, {" + ", ".join(f"0x{x:02X}" for x in tx) + "}, {" + ", ".join(f"0x{x:02X}" for x in rx) + "}},")
            print("};")
        return
    for line in assembler_lines(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else None):
        print(line)


if __name__ == "__main__":
    try:
        main()
    except CodeError as e:
        sys.exit(f"error: {e}")
