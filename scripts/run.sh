#!/bin/bash
# =============================================================================
# Project: ProEm - Open Source Protocol Emulator
# File: scripts/run.sh
# Type: Script: build and run every test, then synthesis
# Author: Paul Vincent Bezzina
# Language: Bash
# Description: Builds the CXXRTL model, runs every test on the UART host link, then the quad-SPI link's own test at four SCK
# rates and a cross-section of the protocol tests over quad SPI. QSPI_ALL=1 reruns every test over quad SPI as well (about
# 20 minutes more). SKIP_SYNTH=1 skips synthesis.
# =============================================================================
set -e
cd "$(dirname "$0")/.."
RTL=$(grep -v '^//' src/files.f | tr '\n' ' ')
YOSYS=${YOSYS:-$(command -v yosys || command -v yowasp-yosys)}
SIMYOSYS=${SIMYOSYS:-$(command -v yowasp-yosys || echo $YOSYS)}
RT=${CXXRTL_RUNTIME:-$(python3 -c "import yowasp_yosys,os;print(os.path.join(os.path.dirname(yowasp_yosys.__file__),'share/include/backends/cxxrtl/runtime'))" 2>/dev/null || echo "$($YOSYS-config --datdir)/include/backends/cxxrtl/runtime")}
TESTS="t_control t_uart t_spi t_i2c t_ps2 t_ethernet t_manchester t_usb t_random t_i2c_target t_branch t_stream t_random_branch t_crc t_standards t_modes t_swd t_jtag t_qspi t_ethernet_tx t_ws2812 t_forward t_symbol"
mkdir -p build
$SIMYOSYS -q -p "read_verilog -sv $RTL; hierarchy -check -top protocol_emulator; proc; flatten; memory -nomap; opt; write_cxxrtl build/emu_sim.h" 2>&1 | grep -v "Replacing memory\|feedback" || true
for t in $TESTS; do g++ -std=c++14 -O2 -I"$RT" -Ibuild sim/$t.cpp -o build/$t; done
echo "== control: auto-baud (16, 7 and 1 clocks per bit), errors, HALT, CLEAR, LINK, watchdog"
for r in 16 7 1; do ./build/t_control $r; done
echo "== UART full duplex (sender 2% fast, then 2% slow), start edge at every phase of the sample count"
./build/t_uart 16 40.8; ./build/t_uart 8 39.2
echo "== SPI controller full duplex and SPI target (SCK half period 4, 6, 12 clocks)"
for d in 4 6 12; do ./build/t_spi $d; done
echo "== I2C controller with a device model (SCL half period 4, 10, 25 clocks)"
for d in 4 10 25; do ./build/t_i2c $d; done
echo "== PS/2 device to host"
for h in 40 12; do ./build/t_ps2 $h; done
echo "== 10BASE-T receive, Manchester decoded on chip (50 and 60 MHz)"
for m in 50 60; do ./build/t_ethernet $m; done
echo "== Manchester transmit, looped back into the other chain (6 and 10 clocks per bit)"
for d in 6 10; do ./build/t_manchester $d; done
echo "== USB low speed receive, transmit and loopback"
./build/t_usb
echo "== randomised programs, 150 per seed"
for m in 0 1; do for s in 1 2 3 4 5 6; do ./build/t_random $s $m 150; done; done
echo "== I2C target: address match, branch on R/W, repeated START (SCL at 417 kHz and 1 MHz)"
for h in 60 25; do ./build/t_i2c_target $h; done
echo "== BRANCH: SWD-style ACK handling and CAN-style arbitration"
./build/t_branch
echo "== DATA streamed during a frame, and underrun"
./build/t_stream
echo "== randomised branch programs, 100 per seed"
for m in 0 1; do for s in 1 2 3; do ./build/t_random_branch $s $m 100; done; done
echo "== CRC: USB CRC16 and CRC5 with ACK reply, CAN CRC-15 with stuffing and ACK slot, random CRCs"
./build/t_crc 60
echo "== 16 more standards: RS-485, MIDI, NMEA 0183, PROFIBUS, Modbus, DMX512, LIN, K-Line, SDI-12, SMBus, MDIO, SD card, 3-wire SPI, DALI, CAN 2.0B, RC5"
./build/t_standards
echo "== SPI controller in all four modes (half period 3 and 6 clocks), both BRANCH rules, NOP"
for d in 3 6; do ./build/t_modes $d; done
echo "== SWD host: JTAG-to-SWD switch, DPIDR, power-up handshake, WAIT, FAULT, parity (SWCLK 6.25, 5 and 1 MHz, 100 kHz)"
for h in 4 5 25 250; do ./build/t_swd $h; done
echo "== JTAG host on both chains: reset, IDCODE, IR and DR scans, read-back, BYPASS (TCK 6.25, 5 and 1 MHz, 250 kHz)"
for h in 4 5 25 100; do ./build/t_jtag $h; done
echo "== quad-SPI host link: strap, idle fill, 10BASE-T frames to 1518 bytes, CS_n cut short, SCK jitter, HOST_FULL flow control (SCK clk/6, /8, /16, /40)"
for h in 3 4 8 20; do ./build/t_qspi $h; done
echo "== 10BASE-T transmit at 50 MHz over quad SPI: 64 to 1518-byte frames, jitter, TP_IDL, link pulse, ARP request and reply"
./build/t_ethernet_tx
echo "== WS2812 LED strips: 3 NRZ bits per LED bit, both links, 60 LEDs streamed over quad SPI"
./build/t_ws2812
PROEM_LINK=qspi ./build/t_ws2812
echo "== chain-to-chain forwarding (v0.7.6): UART to SPI, overflow, UART to UART, off; both links"
./build/t_forward
PROEM_LINK=qspi ./build/t_forward
echo "== programmable line codes: 19 one-pin and 8 two-pin codes out, back in and from a sender off by 1.5 %, 100 random codes, devices, cut-short frames (5, 8 and 40 clocks per level)"
for d in 5 8 40; do ./build/t_symbol $d; done
PROEM_LINK=qspi ./build/t_symbol 8
echo "== over quad SPI: control, SPI, 10BASE-T, CRC, streaming, 16 standards, SWD, JTAG, random programs"
export PROEM_LINK=qspi
./build/t_control 16; ./build/t_spi 6; ./build/t_ethernet 50; ./build/t_crc 60; ./build/t_stream; ./build/t_standards
./build/t_swd 4; ./build/t_jtag 4; ./build/t_random 1 0 150; ./build/t_random_branch 1 1 100; ./build/t_uart 16 40.8
if [ -n "$QSPI_ALL" ]; then
  echo "== QSPI_ALL: every remaining test over quad SPI"
  for d in 4 12; do ./build/t_spi $d; done
  for d in 4 10 25; do ./build/t_i2c $d; done
  for h in 40 12; do ./build/t_ps2 $h; done
  ./build/t_ethernet 60
  for d in 6 10; do ./build/t_manchester $d; done
  ./build/t_usb
  for m in 0 1; do for s in 1 2 3 4 5 6; do ./build/t_random $s $m 150; done; done
  for h in 60 25; do ./build/t_i2c_target $h; done
  ./build/t_branch
  for m in 0 1; do for s in 1 2 3; do ./build/t_random_branch $s $m 100; done; done
  for d in 3 6; do ./build/t_modes $d; done
  for h in 5 25 250; do ./build/t_swd $h; done
  for h in 5 25 100; do ./build/t_jtag $h; done
fi
unset PROEM_LINK
if [ -n "$SKIP_SYNTH" ]; then exit 0; fi
for top in frame_chain line_codec protocol_emulator; do
  if [ -n "$LIBERTY" ]; then
    $YOSYS -p "read_verilog -sv $RTL; synth -flatten -top $top; check -assert; dfflibmap -liberty $LIBERTY; abc -liberty $LIBERTY; opt_clean; tee -o build/area_$top.txt stat -liberty $LIBERTY" > build/synth_$top.log 2>&1
  else
    $YOSYS -p "read_verilog -sv $RTL; synth -flatten -top $top; check -assert; tee -o build/area_$top.txt stat" > build/synth_$top.log 2>&1
  fi
  echo "== synthesis, $top"; grep -E " cells$|Number of cells|Chip area" build/area_$top.txt
done
