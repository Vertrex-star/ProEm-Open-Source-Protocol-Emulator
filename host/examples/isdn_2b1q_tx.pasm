# 2B1Q, the four-level line code of ISDN's U interface, sent on two pins (v0.8), channel A. Data pin uio[0], pair pin uio[1].
# Two bits make one level: 00 is 0, 01 is 1, 11 is 2, 10 is 3. Resistors of 2R from the data pin and R from the pair pin turn
# the levels into 0, 1.1, 2.2 and 3.3 V. The first bit of each pair is only remembered: its rows send nothing.
# This is the line code at ISDN's 80,000 levels a second, not ISDN's framing, scrambling or line voltages.
CHANNEL A
HALT
CLEAR
ORDER msb
LINE  nrz pin=0 pair_pin=1
CLOCK async div=625             # one level: 12.5 us
OUT   always pair
SYMTX 0 0 none next=1 two
SYMTX 0 1 none next=2 two
SYMTX 1 0 0 next=0 two
SYMTX 1 1 1 next=0 two
SYMTX 2 0 3 next=0 two
SYMTX 2 1 2 next=0 two
SYMSET send two
START write bits=0
MAIN  write bits=32
DATA  0x1B 0x1B 0xE4 0x00
RUN   write
