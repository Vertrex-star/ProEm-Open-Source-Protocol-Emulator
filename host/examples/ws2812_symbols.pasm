# WS2812 LED strip with the chip making the pulses (v0.8), channel A. DIN on uio[0].
# The two SYMTX rows are the whole line code: a 0 is one level high and two low, a 1 is two high and one low, 400 ns each.
# The host sends plain colour bytes, 3 entries per LED instead of the 9 of ws2812.pasm.
CHANNEL A
HALT
CLEAR
ORDER msb
LINE  nrz pin=0
CLOCK async div=20              # one line level: 400 ns
OUT   always
SYMTX 0 0 100 next=0
SYMTX 0 1 110 next=0
SYMSET send
START write bits=0
MAIN  write bits=24
DATA  0x00 0xFF 0x00            # green, red, blue
RUN   write
