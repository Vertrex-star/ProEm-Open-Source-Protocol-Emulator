# I2C target (device) at address 0x42, channel A. SDA uio[0], SCL uio[1].
CHANNEL A
ORDER msb
LINE  nrz pin=0
CLOCK sync pin=1 edge=rising
OUT   open_drain i2c
START read bits=0               # an I2C START condition
HDR 1 read 0x42 bits=7          # our address; anything else aborts, with no acknowledge
HDR 2 read any bits=1 capture   # the R/W bit
HDR 3 write 0 bits=1            # acknowledge
BRANCH 0 hdr2 mask=1 value=1 hit=write miss=read
MAIN  follow until_end ack bits=64
RUN
