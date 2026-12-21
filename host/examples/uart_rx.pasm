# UART receive, 115,200 baud, 8N1, channel A. Line: uio[2].
# Returns two entries per character, the byte and its stop bit, then a status.
CHANNEL A
HALT
CLEAR
ORDER lsb
LINE  nrz pin=2
CLOCK async rate=115200
START read 0 bits=1 pin=2       # wait for a start bit
MAIN  read bits=9 pin=2
RUN                             # every character, until halted
