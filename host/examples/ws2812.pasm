# WS2812 LED strip, one red LED, channel A. DIN on uio[0]. Added without any change to the hardware.
# Each LED bit is three 400 ns bits: 100 is a 0, 110 is a 1. LED order is green, red, blue.
CHANNEL A
HALT
CLEAR
ORDER msb
LINE  nrz pin=0
CLOCK async div=20
OUT   always
START write bits=0
MAIN  write bits=72
DATA  0x92 0x49 0x24            # green 0x00
DATA  0xDB 0x6D 0xB6            # red   0xFF
DATA  0x92 0x49 0x24            # blue  0x00
RUN   write
