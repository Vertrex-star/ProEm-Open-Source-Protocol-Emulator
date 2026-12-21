# CAN 2.0A at 1 Mbit/s: a data frame, ID 0x123, one byte 0x5A, channel A. Line: uio[0], open drain.
# The chip stuffs after five equal bits and appends the CRC-15; BRANCH aborts on lost arbitration.
CHANNEL A
ORDER msb
LINE  nrz pin=0 stuff=5 any
CLOCK async rate=1000000
OUT   open_drain
START write 0 bits=1            # start of frame
MAIN  write bits=26
CRCA  bits=15 poly=0x4599 from=start
CRCB  append
BRANCH 0 mismatch hit=abort     # sent recessive, read dominant
DATA  0x24 0b011:3              # ID 0x123, 11 bits
DATA  0b000:3 0b0001:4          # RTR, IDE, r0; length 1
DATA  0x5A
RUN   write
