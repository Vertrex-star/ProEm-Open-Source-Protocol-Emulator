# 10BASE-T receive, every frame, channel B, RD+ on uio[6]. Use the quad-SPI host link.
CHANNEL B
HALT
CLEAR
LINE  manchester pin=6
CLOCK recover div=5 pin=6 end_tick=clock
START read 0xD5 bits=8 pin=6    # start of frame delimiter
MAIN  read until_end pin=6
END   0xFF bits=8 pin=6         # the line high for 8 bit times
RUN
