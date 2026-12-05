# =============================================================================
# Project: ProEm - Open Source Protocol Emulator
# File: host/qspi_rp2040.py
# Type: Host example (MicroPython on the Tiny Tapeout demo board's RP2040)
# Author: Paul Vincent Bezzina
# Language: MicroPython
# Description: Quad-SPI host link from the demo board's RP2040, with a PIO state machine clocking one nibble each way per
# SCK cycle. NOT YET RUN ON HARDWARE: the link itself is tested in simulation (sim/t_qspi.cpp, test/test.py) and proven
# (formal/qspi_target.sby); this file shows how the pins line up and has not been tried on a board.
#
# Demo board wiring (Tiny Tapeout demo PCB README, "TT Pin | RP2040 Pin" table):
#   ui[0] SCK    GPIO9   side-set pin
#   ui[1] CS_n   GPIO10  plain GPIO
#   ui[2] LINK_SEL GPIO11 high through reset selects quad SPI
#   ui[7:4] IN[3:0]  GPIO20..17, so IN[0] is GPIO17: "out pins, 4" with out_base 17
#   uo[3:0] OUT[3:0] GPIO8..5, so OUT[0] is GPIO5: "in pins, 4" with in_base 5. GPIO6 to 8 are shared on the board and
#           reach the RP2040 only while GPIO1 is high.
#   uo[4] HOST_FULL_A GPIO13, uo[5] HOST_FULL_B GPIO14
# The input DIP switches must be off so that the RP2040 drives ui[7:0].
# =============================================================================

import rp2
from machine import Pin
import proem_host as ph

PIO_HZ = 25_000_000  # with the delays below: SCK low 3 cycles (120 ns), high 2 cycles (80 ns), SCK 5 MHz. Each level must
                     # last 3 chip clocks (60 ns at 50 MHz); lower PIO_HZ for a slower chip clock.


@rp2.asm_pio(out_init=(rp2.PIO.OUT_LOW,) * 4, sideset_init=rp2.PIO.OUT_LOW, out_shiftdir=rp2.PIO.SHIFT_LEFT,
             in_shiftdir=rp2.PIO.SHIFT_LEFT, autopull=True, pull_thresh=8, autopush=True, push_thresh=8)
def qspi_nibble():
    out(pins, 4).side(0)[1]   # SCK low, next nibble on IN[3:0] (waits here, SCK low, until a byte is queued)
    in_(pins, 4).side(0)      # read OUT[3:0] at the end of the low level
    nop().side(1)[1]          # rising edge: the chip takes IN[3:0]


class QspiLink:
    def __init__(self, sm_id=0):
        Pin(1, Pin.OUT, value=1)                      # connect uo[3:1] to the RP2040
        self.cs = Pin(10, Pin.OUT, value=1)
        self.full = (Pin(13, Pin.IN), Pin(14, Pin.IN))
        self.sm = rp2.StateMachine(sm_id, qspi_nibble, freq=PIO_HZ, out_base=Pin(17), in_base=Pin(5), sideset_base=Pin(9))
        self.sm.active(1)
        self.ret = ph.QspiReturn()

    def transfer(self, data):
        """One CS_n-low transaction: send data (instruction bytes, or 0x00 to poll), return the events read back."""
        self.cs.value(0)                              # CS_n setup: a Python call is far longer than 5 chip clocks
        got = []
        for b in data:
            self.sm.put(b << 24)
            got.append(self.sm.get() & 0xFF)
        self.cs.value(1)
        return self.ret.feed(got)

    def send(self, program, chunk=16):
        """Send instruction bytes, up to chunk bytes per transaction, waiting on HOST_FULL before each DATA instruction.
        Returns the events read meanwhile."""
        events = []
        batch = []
        for ins in ph.split_instructions(program):
            if ph.is_data_instruction(ins[0]):
                if batch:
                    events += self.transfer(batch)
                    batch = []
                while self.full[(ins[0] >> 3) & 1].value():   # read well over 5 chip clocks after the last SCK rise
                    events += self.transfer([0] * 4)
                events += self.transfer(ins)
                continue
            if len(batch) + len(ins) > chunk:
                events += self.transfer(batch)
                batch = []
            batch += ins
        if batch:
            events += self.transfer(batch)
        return events

    def poll(self, n=16):
        return self.transfer([0] * n)


# Example, after selecting the project with the Tiny Tapeout SDK, starting its clock and resetting it with LINK_SEL high
# (GPIO11 high while rst_n rises, as in the SDK's reset call with the inputs set first):
#   link = QspiLink()
#   first, rest = ph.uart_tx(0, 115200, b"A0000")
#   print(link.send(first + rest))
#   print(link.poll())
