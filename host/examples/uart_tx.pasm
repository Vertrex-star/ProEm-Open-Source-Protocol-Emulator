# UART transmit, 115,200 baud, 8N1, channel A. Line: uio[0].
CHANNEL A
CLEAR
ORDER lsb
LINE  nrz pin=0
CLOCK async rate=115200
OUT   always idle_high
START write 0 bits=1            # the start bit
MAIN  write bits=9              # 8 data bits and the stop bit
DATA  0x48 1:1  0x69 1:1  0x21 1:1    # "Hi!": each byte, then its stop bit
RUN                             # one frame per character while data waits
