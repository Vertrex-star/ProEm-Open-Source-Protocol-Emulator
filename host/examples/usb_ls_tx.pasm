# USB low speed: a DATA1 packet with its CRC-16, channel B. D+ uio[3], D- uio[4].
# NRZI, bit stuffing, the CRC and the end of packet are all made on chip.
CHANNEL B
LINE  nrzi_pair pin=3 pair_pin=4 stuff=6
CLOCK recover div=33
OUT   sending pair eop
START write 0x80 bits=8         # SYNC
HDR 1 write 0x4B bits=8         # PID DATA1
MAIN  write bits=32
CRCA  bits=16 poly=0x8005 from=main ones
CRCB  append invert
DATA  0xFF 0xFF 0x7E 0x00
RUN   write
