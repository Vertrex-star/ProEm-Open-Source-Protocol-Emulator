# NEC infrared remote: address 0x04, command 0x08, each followed by its complement (v0.8), channel A. LED driver on uio[0].
# A 0 is a mark and one space, a 1 a mark and three spaces, 562.5 us each. The 9 ms mark and 4.5 ms space of the leader are no
# data bits: they go out as raw levels, as START, HDR 1 and HDR 2. The tail is the stop pulse. (38 kHz carrier: outside the chip.)
CHANNEL A
HALT
CLEAR
ORDER lsb
LINE  nrz pin=0
CLOCK async div=28125           # one line level: 562.5 us
OUT   always
SYMTX 0 0 10 next=0
SYMTX 0 1 1000 next=0
SYMSET send raw=3 tail=10
START write 0xFF bits=8
HDR 1 write 0xFF bits=8
HDR 2 write 0x00 bits=8
MAIN  write bits=32
DATA  0x04 0xFB 0x08 0xF7
RUN   write
