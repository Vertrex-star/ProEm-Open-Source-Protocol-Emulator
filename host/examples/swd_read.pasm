# SWD host, 5 MHz: read DPIDR, channel A. SWDIO uio[0], SWCLK uio[2]. The target must already be in SWD mode.
CHANNEL A
HALT
CLEAR
ORDER lsb
LINE  nrz pin=0
CLOCK generate div=5 pin=2
OUT   sending
START write 0xA5 bits=8         # request: DP read, address 0
HDR 1 read any bits=2           # turnaround
HDR 2 read any bits=3 capture   # acknowledge
BRANCH 0 hdr2 mask=7 value=1 hit=keep miss=abort     # OK continues, WAIT and FAULT stop
MAIN  follow bits=33            # 32 data bits and parity
RUN   read
