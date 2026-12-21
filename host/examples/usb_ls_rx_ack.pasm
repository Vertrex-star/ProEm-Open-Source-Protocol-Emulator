# USB low speed: receive DATA packets, check the CRC-16, answer a good one with ACK. Channel A.
# D+ uio[0], D- uio[1]. The answer comes from the chip, 3 bit times after the packet.
CHANNEL A
LINE  nrzi_pair pin=0 pair_pin=1 stuff=6
CLOCK recover div=33 end_tick=middle
OUT   sending pair eop
START read 0x80 bits=8          # SYNC
HDR 1 read any bits=8 capture   # PID, returned to the host
MAIN  read until_end
END   0b11 bits=2 pin=0 pair_pin=1 error      # two bit times of SE0
CRCA  bits=16 poly=0x8005 from=main ones
CRCB  check residue=0x800D
REPLY good 0xD280 bits=16 gap=3   # SYNC, then PID ACK
RUN
