# Formal proofs

Formal verification proves a property holds for every possible input sequence, not just the ones a
test happens to try. Each proof here wraps one RTL module, unchanged, in a harness that adds a
small reference model and assertions, then runs [SymbiYosys](https://github.com/YosysHQ/sby) (SBY).
Where possible the reference is written from the ISA, not from the RTL, so a disagreement between
the two fails the proof. The verification report (`docs/verification_report.pdf`) explains the
method and how far each proof can be trusted.

| Module | What is proved | Engine |
| --- | --- | --- |
| `host_fifo` | Occupancy never exceeds the depth; `full` and `empty` are exact; flush empties it; any value written comes out unchanged and in order | `abc pdr` |
| `frame_buffer` | Same as above, plus commit and rollback: rollback discards exactly the uncommitted entries, committed entries survive, and reads only ever see committed entries | `abc pdr` |
| `uart_tx` | Every frame is a start bit, 8 data bits LSB first, and a stop bit, each held for exactly the `clk_ratio` taken when the frame started, for every ratio from 1 to 15, with `clk_ratio` free to change on any clock (as `LINK` can); the line idles high and `tx_ready` is exact | `abc pdr` |
| `uart_rx` | Against a reference host sending `0x55` then any bytes with any gaps: locks to the exact ratio, never passes the `0x55` on, delivers every later byte once, unchanged, in order, with no frame error. With the pin free: one event at a time, never on consecutive clocks, nothing before lock, rate fixed once locked. Ratios 1 to 4 (task `wide`: 1 to 7) | `abc pdr` |
| `qspi_target` | v0.7.4 quad-SPI host link, against a reference host in SPI mode 0 with each SCK level 3 clocks (clk/6, the fastest allowed) or longer, CS_n raised at any point: every byte the host sends reaches the control unit exactly once and unchanged within 4 clocks of its last edge, never on consecutive clocks, half bytes dropped; every byte the return path offers is taken at once when the target holds none, and reaches the host exactly once, in order, with `0x00` only when nothing was waiting and a half-read byte sent again whole; OUT[3:0] changes only in the 3 clocks after an SCK rising edge or a CS_n edge (exact: 2 fails). Task `free`: with the pins unconstrained, no byte on consecutive clocks, nothing taken or delivered while the link is not selected | `abc pdr` |
| `control_unit` | Against a second decoder written from the ISA: operand count of every opcode, `cfg_sel` and every field, START's alignment of VALUE, exactly one pulse per instruction on its own chain, DATA length and value, LINE, CLOCK, OUT and LINK kept until rewritten or cleared, `cmd_error` exactly when the ISA says, including the v0.7.2 length ranges (START CYC 0–8, HDR CYC 1–8, END LEN 1–16) | `abc pdr` |
| `return_path` | On either host link: every byte handed on is the next byte of the accepted messages in the ISA's two-byte format; handshakes match a round-robin reference arbiter; no source waits behind more than two messages; every link event is reported exactly once. On the quad-SPI link a byte leaves exactly when one is offered and the target takes it, and the offer is held until then. Task `line` also decodes `tx_serial` (bounded, 50 clocks) and checks progress: a byte on offer goes to the UART within one byte time (exactly 10 bit times) | `abc pdr`, BMC |
| `entry_dispatch` | With the real `frame_buffer`: every committed entry leaves exactly once, unchanged, in order, on the right port; one entry in flight, no idle clock while one waits; wire entries discarded only between a flush and the next status entry; `frame_mark` exactly once per status entry | `abc pdr` |
| `branch_unit` | The two BRANCH rules behave as the ISA describes: compare with mask and value, hit and miss actions, read-back mismatch and CRC-result sources, rule 0 before rule 1, each rule acts at most once per frame, `stall`, `hit`, `branch_abort` and `line_watch` timing | `abc pdr` |
| `crc_unit` | The 8-bit-per-clock update equals a bit-by-bit CRC of the configured width (1 to 16, any polynomial, any chunk of 1 to 8 bits), kept right aligned; `good` is exactly "register equals residue"; `crc_out` is the register top aligned, inverted when asked; feeding the register its own value top bit first always leaves zero; the configuration outputs match the last write | `abc pdr` |
| `line_codec` | Entry accounting against a reference count: `tx_done` is never pulsed without an outstanding entry, at most four are ever outstanding, and once idle for three clocks every accepted entry has had exactly one `tx_done`, including entries dropped by any pattern of cancels; with DRIVE 00 no output enable is set; open drain only pulls low; the clock output is only enabled when the codec generates the clock. Task `sample` (v0.7.4): on an NRZ line with an ASYNC or RECOVER clock, for any divider, the codec samples exactly in the middle of every bit cell after an edge (half a bit after it, then every DIV clocks) and nowhere else, never on the clock of an edge, so no bit is skipped or read twice; it fails on v0.7.3, whose bit timer could sample a start bit twice | `abc pdr`, k-induction |
| `line_codec`, data (`line_codec_data.sby`) | What is sent and decoded on a timed line (ASYNC or RECOVER), for every code, stuffing length, polarity and drive mode and any DIV from 2 to 2^20. Task `send`: every clock of every bit on both pads, the bits in order with each stuff bit in its place, the held level between entries, the USB, Manchester and plain ends of packet. Task `receive`: for any waveform, each sample gives the bit the code defines, exactly the stuff bits are dropped, and `code_error` rises exactly on a wrong one. The reference keeps the last 15 wire bits and applies the standards' rule (the bit after N equal bits is a stuff bit) instead of counting runs as the codec does. Not covered: cancels, timed gaps, and which edges a Manchester receiver takes as mid-bit | k-induction |
| `symbol_coder` (v0.8.0) | Every possible pair of tables, any mode. Off: plain wiring. Sending: each group of levels handed to the codec is the one the tables give, in order; raw entries go unchanged; the tail comes once, after the last entry, and the end of frame after it; every entry is reported finished exactly once, also when cancelled. Receiving: ticks, bits and code errors follow the table one clock after each level. The codec is modelled by its contract (up to two groups at a time, each reported once, in order). Two-pin lines (four levels) and levels that carry two bits are included. Whether a receive table matches a send table is not part of the proof: `proem_codes.py` builds it and `t_symbol` tests it | k-induction |
| `line_codec`, second pin (`line_codec_two.sby`, v0.8.0) | On a two-pin line, for any clock source, divider and drive mode: the pair pin always equals the data pin of an ordinary codec given the second stream, and the data pin and all reports equal those of an ordinary codec given the first, so the data pin's proofs hold for both. Timed waits are not covered | k-induction |
| `line_codec`, SPI controller (`line_codec_spi.sby`) | GENERATE clock, push-pull, NRZ, all four SPI modes, DRIVE sending or always, any DIV from 2. A device clocked by the SCK pad alone collects the queued bits in order; one clock pulse per bit and none without one; each half is DIV clocks; MOSI is let go (or idle) while reading; the pins are read once per bit, at the sampling edge; the chip select is active for every bit. With DRIVE sending in modes 1 and 3, the last bit before a pause is released on its own sampling edge (see the ISA document); the proof allows exactly that case | k-induction |
| `line_codec`, I2C controller (`line_codec_i2c.sby`) | GENERATE clock, open drain, OUT I2C, any DIV from 4, on a modelled bus: each wire is low if either side pulls it, and the chip sees it three clocks late. Bits are on SDA before SCL rises, in order; SDA moves while SCL is high only for START, repeated START and STOP, each of which is really made and only where asked; every step lasts DIV clocks, counted from when SCL is seen high, however long the device stretches it; one read per bit, of the value SDA had when SCL rose; neither wire is driven high. Assumes the device starts to hold SCL low only while it is low, and moves SDA only while SCL is low | k-induction |
| `line_codec`, target (`line_codec_target.sby`) | SYNC clock with any timing, as SPI target or I2C target. The line holds the next queued bit until the non-sampling edge; each bit is sampled exactly once (on SPI, if it was queued before its sampling edge); an I2C target moves SDA only while it sees SCL low and lets go after the last bit; START and STOP are reported exactly when SDA moves while SCL is high | k-induction |
| `start_router` | Against the ISA's ordering rule: headers from 1, the first unconfigured one ends the list, headers outside the group skipped; with in-order success at most one running block waits, and MAIN starts exactly when all have succeeded | `abc pdr` |
| `first_counter` | START from the instruction's point of view: with VALUE aligned as the control unit does it, succeeds exactly when the last CYC bits on its pin equal VALUE in the chain's bit order; condition START; write START; reported value and push | `abc pdr` |
| `header_counter` | Bit-by-bit compare in the chain's order; `fail` on the first wrong bit and never otherwise; ANY returns the received field as a plain number; SEEK waits without failing; write headers push at once | `abc pdr` |
| `main_counter` | One symbolic bit followed end to end. Reading: every bit taken comes back once, in place, in entries of 8 with a short last one, and the frame completes on the BITS-th bit. Writing: host-entry bits leave in order, split at frame ends, BITS per frame. Every entry is zero above its length. A branch abort keeps the finished byte still waiting. BITS 1 to 65535 | k-induction |
| `end_counter` | Succeeds on exactly the tick where the last LEN bits equal PATTERN in the chain's order, not before LEN bits; LEN above 16 behaves as 16 | `abc pdr` |
| `watchdog` | Fires exactly WDOG quiet clocks after the last activity or timeout, repeats while stalled, never with a limit of 0. Full 16-bit range | k-induction |

Every job also has a `cover` task that shows the interesting cases are reachable (the FIFO fills,
a byte arrives at the smallest ratio, a source waits behind two messages, a tracked bit is the last
of a short byte), so a proof cannot pass because its assumptions left nothing to check.

## Helper invariants and peeks

`watchdog` and `main_counter` count to 65,535, which PDR does not get through in reasonable time.
Their harnesses add helper invariants that tie the module's internal registers to the reference
(read with `connect -set` after `flatten` in the `.sby`, since Yosys cannot read hierarchical
names), and k-induction then closes in a few steps. A helper invariant is proved like any other
assertion, so it cannot make a proof pass that should fail. They sit inside `` `ifndef MUTATION ``
so that mutation testing only counts faults caught by the spec properties.

`return_path` also uses `connect` to read the byte stream between `return_path` and its `uart_tx`
or the quad-SPI target: there the spec is written against that interface, and `uart_tx_formal` and
`qspi_target_formal` prove the rest. `line_codec`'s `sample` task reads the codec's sample strobe and
its bit timer the same way, but works out the line's edges itself from the pins and LINE, so a codec
that misjudged an edge cannot hide it; helper invariants tie the timer to the position in the bit
cell and the codec's last line level to the harness's, and k-induction proves it in a second.

## Assumptions

Each `assume` is a promise about the module's surroundings, and each is discharged by another proof
or by a rule the ISA puts on the host. For example, `control_unit` assumes bytes never arrive on two
consecutive clocks, which `uart_rx` proves; `first_counter` assumes VALUE is aligned as the control
unit aligns it, which `control_unit` proves. The full table is in the verification report.

## Mutation testing

`scripts/codec_faults.py` checks the four proofs of the line codec's data with 66 chosen faults, and those of the symbol coder and the second pin with 41, helper invariants off:
wrong NRZI toggles, stuff bits early, late or of the wrong value, half bits swapped, SE0 on one line, and
the two end-of-packet bugs fixed in v0.7.5, a clock half too short, stretching ignored, a START or STOP left out,
SDA moving at the wrong time, a tail left out, an entry never reported, the second pin a bit behind. All 107 are caught.

`scripts/mutate.py` plants small faults (a stuck, inverted or swapped bit on a cell) in the module
under each proof, one at a time, with Yosys's `mutate` pass. Each fault is killed (the proof fails),
equivalent (proved to change nothing at the outputs), or a gap (it changes behaviour and the proof
still passes). The score per proof is in the verification report.

```sh
python3 scripts/mutate.py                 # every proof, 16 faults each (takes hours)
python3 scripts/mutate.py header_counter  # one proof; results in build/mutate/header_counter/
python3 scripts/mutate.py qspi_target -n 120   # more faults for one proof
```

`line_codec_sample` and `return_path_line` mutate against the `sample` and `line` tasks of
`line_codec.sby` and `return_path.sby`.

## Size

The proofs use small parameters (4-bit UART ratios, 4-entry buffers). The two FIFOs are also
proved at the chip's own size: `host_fifo` and `frame_buffer` have a `prove_8` task (every property,
PDR, depth 8) and a `prove_chip` task (k-induction at depth 32 and 64: occupancy, commit point and
flags, tied to the RTL's pointers). Data order at 32 and 64 entries rests on the code being the same
at every depth. The counters in the frame chain are proved at the chip's own widths.

## Running

Install the [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build) (it includes Yosys,
SBY, yices and ABC), then:

```sh
bash scripts/formal.sh                  # every proof, prove and cover tasks, a few minutes
FORMAL_DEEP=1 bash scripts/formal.sh    # also uart_rx wide and return_path line, about 20 minutes more
cd formal && sby -f uart_tx.sby         # one proof, all its tasks; results in formal/uart_tx_prove/ and uart_tx_cover/
```

A failing proof writes a counterexample waveform, `formal/<name>_prove/engine_0/trace.vcd`, which
opens in GTKWave or Surfer. The `formal` GitHub workflow runs every proof on each push and keeps the
results as an artifact.

## Not yet covered

The integration of the frame chain, the channel and the chip core (covered by the pin-level suite,
sigrok and coverage instead), and the line codec's bit-level timing apart from where an NRZ line is sampled (covered by every
standards test at the pins). See the verification report for the full list.
