# I2C controller, 100 kHz, channel A: device 0x48, register 0x05. One program for both directions.
# SDA uio[0], SCL uio[2], both open drain with pull-ups.
CHANNEL A
ORDER msb
LINE  nrz pin=0
CLOCK generate rate=100000 pin=2 idle_high
OUT   open_drain idle_high i2c  # START, repeated START and STOP are made on chip
WDOG  4000
START write 0x90 bits=8         # address 0x48, write
HDR 1 read  0 bits=1            # acknowledge
HDR 2 write 0x05 bits=8         # register
HDR 3 read  0 bits=1            # acknowledge
HDR 4 write 0x91 bits=8 on_read restart   # address 0x48, read, after a repeated START
HDR 5 read  0 bits=1 on_read    # acknowledge
MAIN  follow bits=16 ack        # two bytes, direction from RUN
RUN   read                      # RUN write, after two DATA bytes, writes the register instead
