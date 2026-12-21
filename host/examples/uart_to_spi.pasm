# UART to SPI bridge with no host in the loop. UART in on uio[2] at 115,200 baud (channel A);
# SPI out on channel B: MOSI uio[3], SCK uio[5], chip select uo[7].
CHANNEL B
HALT
CLEAR
ORDER msb
LINE  nrz pin=3
CLOCK generate div=4 pin=5
OUT   always
START write bits=0
MAIN  write bits=8
RUN                             # a frame whenever an entry is waiting

CHANNEL A
HALT
CLEAR
ORDER lsb
LINE  nrz pin=2
CLOCK async rate=115200
OUT   off forward               # received data goes to channel B, not to the host
START read 0 bits=1 pin=2
MAIN  read bits=8 pin=2
RUN
