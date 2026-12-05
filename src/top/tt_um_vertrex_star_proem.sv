// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: src/top/tt_um_vertrex_star_proem.sv
// Module: tt_um_vertrex_star_proem
// Type: Top level (Tiny Tapeout wrapper)
// Hierarchy: tt_um_vertrex_star_proem
// Submodules: protocol_emulator
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Tiny Tapeout top level: maps the chip core onto ui_in, uo_out and the uio pins, with channel A on uio[2:0] and
// channel B on uio[5:3]. Host link, chosen by ui_in[2] at reset: the Tiny Tapeout UART pins (RX on ui_in[3], TX on uo_out[4],
// bridged to USB serial by the demo board's RP2040), or quad SPI (SCK ui_in[0], CS_n ui_in[1], IN ui_in[7:4], OUT uo_out[3:0]).
// It holds no logic of its own beyond the pin map, the output select and the output enables.
// =============================================================================

module tt_um_vertrex_star_proem (
	input logic [7:0] ui_in,
	output logic [7:0] uo_out,
	input logic [7:0] uio_in,
	output logic [7:0] uio_out,
	output logic [7:0] uio_oe,
	input logic ena,
	input logic clk,
	input logic rst_n
);

logic tx_serial;
logic data_out_a;
logic data_oe_a;
logic pair_out_a;
logic pair_oe_a;
logic clock_out_a;
logic clock_oe_a;
logic select_out_a;
logic armed_a;
logic host_full_a;
logic data_out_b;
logic data_oe_b;
logic pair_out_b;
logic pair_oe_b;
logic clock_out_b;
logic clock_oe_b;
logic select_out_b;
logic armed_b;
logic host_full_b;
logic baud_locked;
logic link_qspi;
logic [3:0] qspi_out;
logic unused;

protocol_emulator core (
	.clk(clk),
	.rst_n(rst_n),
	.rx_serial(ui_in[3]),
	.link_sel(ui_in[2]),
	.qspi_sck(ui_in[0]),
	.qspi_cs_n(ui_in[1]),
	.qspi_in(ui_in[7:4]),
	.pin_in(uio_in),
	.tx_serial(tx_serial),
	.data_out_a(data_out_a),
	.data_oe_a(data_oe_a),
	.pair_out_a(pair_out_a),
	.pair_oe_a(pair_oe_a),
	.clock_out_a(clock_out_a),
	.clock_oe_a(clock_oe_a),
	.select_out_a(select_out_a),
	.armed_a(armed_a),
	.host_full_a(host_full_a),
	.data_out_b(data_out_b),
	.data_oe_b(data_oe_b),
	.pair_out_b(pair_out_b),
	.pair_oe_b(pair_oe_b),
	.clock_out_b(clock_out_b),
	.clock_oe_b(clock_oe_b),
	.select_out_b(select_out_b),
	.armed_b(armed_b),
	.host_full_b(host_full_b),
	.baud_locked(baud_locked),
	.link_qspi(link_qspi),
	.qspi_out(qspi_out)
);

// UART link: the pins of v0.7.3. Quad-SPI link: OUT[3:0] on uo[3:0] and HOST_FULL_A on uo[4] in place of TX.
assign uo_out = link_qspi ? {select_out_b, select_out_a, host_full_b, host_full_a, qspi_out}
	: {select_out_b, select_out_a, host_full_b, tx_serial, armed_b, armed_a, baud_locked, host_full_a};
assign uio_out = {2'b00, clock_out_b, pair_out_b, data_out_b, clock_out_a, pair_out_a, data_out_a};
assign uio_oe = {2'b00, clock_oe_b, pair_oe_b, data_oe_b, clock_oe_a, pair_oe_a, data_oe_a};
assign unused = &{ena, 1'b0};

endmodule
