# SPI controller, mode 0, MSB first, SCK 6.25 MHz, one 16-bit transfer, channel A.
# MOSI uio[0], SCK uio[2], chip select uo[6].
CHANNEL A
HALT
CLEAR
ORDER msb
LINE  nrz pin=0
CLOCK generate div=4 pin=2      # 4 clocks per half period
OUT   always
START write bits=0              # no start bits
MAIN  write bits=16
DATA  0xA5 0x3C
RUN   write                     # once
