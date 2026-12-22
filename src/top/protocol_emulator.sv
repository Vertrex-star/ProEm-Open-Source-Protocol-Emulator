// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: src/top/protocol_emulator.sv
// Module: protocol_emulator
// Type: Top level (chip core)
// Hierarchy: tt_um_vertrex_star_proem > protocol_emulator
// Submodules: uart_rx, qspi_target, control_unit, emulator_channel (x2), forward_path (x2), return_path
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Chip core: synchronises every input pin, receives instructions on the host link (the UART, or quad SPI when
// link_sel is high at reset), and runs the two emulator channels A and B side by side. Received data, frame status and link
// events go back to the host through the return path, on the same link. With OUT bit 0 set on a chain, its received data
// goes into the other chain's host FIFO instead (forward_path, v0.7.6).
// =============================================================================

module protocol_emulator #(
	parameter int RATIO_WIDTH = 16,
	parameter int blocks = 7,
	parameter int buffer_depth = 64,
	parameter int host_depth = 32
) (
	input logic clk,
	input logic rst_n,
	input logic rx_serial,
	input logic link_sel,
	input logic qspi_sck,
	input logic qspi_cs_n,
	input logic [3:0] qspi_in,
	input logic [7:0] pin_in,

	output logic tx_serial,
	output logic data_out_a,
	output logic data_oe_a,
	output logic pair_out_a,
	output logic pair_oe_a,
	output logic clock_out_a,
	output logic clock_oe_a,
	output logic select_out_a,
	output logic armed_a,
	output logic host_full_a,
	output logic data_out_b,
	output logic data_oe_b,
	output logic pair_out_b,
	output logic pair_oe_b,
	output logic clock_out_b,
	output logic clock_oe_b,
	output logic select_out_b,
	output logic armed_b,
	output logic host_full_b,
	output logic baud_locked,
	output logic link_qspi,
	output logic [3:0] qspi_out
);

logic [7:0] pinSync;
logic [7:0] pinStable;
logic [7:0] pins;
logic [RATIO_WIDTH-1:0] rx_ratio;
logic [RATIO_WIDTH-1:0] tx_ratio;
logic [7:0] rx_data;
logic [3:0] cfg_sel;
logic [7:0] cfg_compare;
logic [7:0] cfg_cycles;
logic [2:0] cfg_pin;
logic [1:0] cfg_group;
logic [15:0] cfg_main_cycles;
logic [15:0] cfg_end_pattern;
logic [2:0] cfg_pin_b;
logic [1:0] run_mode;
logic [11:0] host_wdata;
logic [15:0] line_a;
logic [15:0] line_b;
logic [31:0] clock_a;
logic [31:0] clock_b;
logic [7:0] out_a;
logic [7:0] out_b;
logic [15:0] link_div;
logic [3:0] host_len_a;
logic [7:0] host_data_a;
logic [3:0] host_len_b;
logic [7:0] host_data_b;
logic [3:0] events;
logic rx_valid;
logic rx_error;
logic [7:0] uart_data;
logic uart_valid;
logic uart_error;
logic [7:0] qspi_data;
logic qspi_valid;
logic qspi_take;
logic byte_avail;
logic [7:0] byte_data;
logic selSync;
logic selStable;
logic [1:0] selCount;
logic sym_we_a;
logic sym_we_b;
logic [1:0] sym_sel;
logic cmd_error;
logic cfg_we_a;
logic cfg_we_b;
logic cfg_capture;
logic cfg_write;
logic cfg_sr;
logic cfg_any;
logic cfg_seek;
logic cfg_follow;
logic cfg_wait_end;
logic cfg_ack;
logic cfg_pair;
logic cfg_invert;
logic cfg_error;
logic run_a;
logic run_b;
logic halt_a;
logic halt_b;
logic clear_a;
logic clear_b;
logic host_we_a;
logic host_we_b;
logic host_valid_a;
logic host_valid_b;
logic host_ready_a;
logic host_ready_b;
logic rst_a;
logic rst_b;
// Forwarding (v0.7.6): what each channel's host FIFO is written with, and what the return path sees of each chain.
logic ch_we_a;
logic ch_we_b;
logic [11:0] ch_wdata_a;
logic [11:0] ch_wdata_b;
logic ch_ready_a;
logic ch_ready_b;
logic ret_valid_a;
logic ret_valid_b;
logic [3:0] ret_len_a;
logic [3:0] ret_len_b;
logic [7:0] ret_data_a;
logic [7:0] ret_data_b;

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		pinSync <= '0;
		pinStable <= '0;
		pins <= '0;
	end else begin
		pinSync <= pin_in;
		pinStable <= pinSync;
		pins <= pinStable;
	end
end

// The host link is chosen once, from link_sel a few clocks after reset (through a synchroniser), and stays until the next
// reset: UART when low, quad SPI when high.
always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		selSync <= 1'b0;
		selStable <= 1'b0;
		selCount <= '0;
		link_qspi <= 1'b0;
	end else begin
		selSync <= link_sel;
		selStable <= selSync;
		if (selCount != 2'd3) begin
			selCount <= selCount + 2'd1;
			if (selCount == 2'd2) begin
				link_qspi <= selStable;
			end
		end
	end
end

assign rx_data = link_qspi ? qspi_data : uart_data;
assign rx_valid = link_qspi ? qspi_valid : uart_valid;
assign rx_error = uart_error && !link_qspi;

assign rst_a = rst_n && !clear_a;
assign rst_b = rst_n && !clear_b;
assign tx_ratio = (link_div != 16'd0) ? link_div : rx_ratio;
assign events = {host_we_b && host_full_b, host_we_a && host_full_a, cmd_error, rx_error};

uart_rx #(
	.RATIO_WIDTH(RATIO_WIDTH)
) receiver (
	.clk(clk),
	.rst_n(rst_n),
	.rx_serial(rx_serial),
	.clk_ratio(rx_ratio),
	.locked(baud_locked),
	.rx_data(uart_data),
	.rx_valid(uart_valid),
	.frame_error(uart_error)
);

qspi_target host_qspi (
	.clk(clk),
	.rst_n(rst_n),
	.enable(link_qspi),
	.sck(qspi_sck),
	.cs_n(qspi_cs_n),
	.din(qspi_in),
	.tx_avail(byte_avail),
	.tx_byte(byte_data),
	.tx_take(qspi_take),
	.dout(qspi_out),
	.rx_data(qspi_data),
	.rx_valid(qspi_valid)
);

control_unit control (
	.clk(clk),
	.rst_n(rst_n),
	.rx_data(rx_data),
	.rx_valid(rx_valid),
	.cfg_we_a(cfg_we_a),
	.cfg_we_b(cfg_we_b),
	.cfg_sel(cfg_sel),
	.cfg_compare(cfg_compare),
	.cfg_cycles(cfg_cycles),
	.cfg_pin(cfg_pin),
	.cfg_capture(cfg_capture),
	.cfg_write(cfg_write),
	.cfg_group(cfg_group),
	.cfg_sr(cfg_sr),
	.cfg_any(cfg_any),
	.cfg_seek(cfg_seek),
	.cfg_follow(cfg_follow),
	.cfg_main_cycles(cfg_main_cycles),
	.cfg_wait_end(cfg_wait_end),
	.cfg_ack(cfg_ack),
	.cfg_end_pattern(cfg_end_pattern),
	.cfg_pin_b(cfg_pin_b),
	.cfg_pair(cfg_pair),
	.cfg_invert(cfg_invert),
	.cfg_error(cfg_error),
	.run_a(run_a),
	.run_b(run_b),
	.run_mode(run_mode),
	.halt_a(halt_a),
	.halt_b(halt_b),
	.clear_a(clear_a),
	.clear_b(clear_b),
	.host_we_a(host_we_a),
	.host_we_b(host_we_b),
	.host_wdata(host_wdata),
	.line_a(line_a),
	.line_b(line_b),
	.clock_a(clock_a),
	.clock_b(clock_b),
	.out_a(out_a),
	.out_b(out_b),
	.link_div(link_div),
	.sym_we_a(sym_we_a),
	.sym_we_b(sym_we_b),
	.sym_sel(sym_sel),
	.cmd_error(cmd_error)
);

emulator_channel #(
	.blocks(blocks),
	.buffer_depth(buffer_depth),
	.host_depth(host_depth)
) channel_a (
	.clk(clk),
	.rst_n(rst_a),
	.pins(pins),
	.cfg_we(cfg_we_a),
	.cfg_sel(cfg_sel),
	.cfg_compare(cfg_compare),
	.cfg_cycles(cfg_cycles),
	.cfg_pin(cfg_pin),
	.cfg_capture(cfg_capture),
	.cfg_write(cfg_write),
	.cfg_group(cfg_group),
	.cfg_sr(cfg_sr),
	.cfg_any(cfg_any),
	.cfg_seek(cfg_seek),
	.cfg_follow(cfg_follow),
	.cfg_main_cycles(cfg_main_cycles),
	.cfg_wait_end(cfg_wait_end),
	.cfg_ack(cfg_ack),
	.cfg_end_pattern(cfg_end_pattern),
	.cfg_pin_b(cfg_pin_b),
	.cfg_pair(cfg_pair),
	.cfg_invert(cfg_invert),
	.cfg_error(cfg_error),
	.run(run_a),
	.run_mode(run_mode),
	.halt(halt_a),
	.host_we(ch_we_a),
	.host_wdata(ch_wdata_a),
	.line_config(line_a),
	.clock_config(clock_a),
	.out_config(out_a),
	.sym_we(sym_we_a),
	.sym_sel(sym_sel),
	.host_ready(ch_ready_a),
	.host_valid(host_valid_a),
	.host_len(host_len_a),
	.host_data(host_data_a),
	.host_full(host_full_a),
	.armed(armed_a),
	.data_out(data_out_a),
	.data_oe(data_oe_a),
	.pair_out(pair_out_a),
	.pair_oe(pair_oe_a),
	.clock_out(clock_out_a),
	.clock_oe(clock_oe_a),
	.select_out(select_out_a)
);

emulator_channel #(
	.blocks(blocks),
	.buffer_depth(buffer_depth),
	.host_depth(host_depth)
) channel_b (
	.clk(clk),
	.rst_n(rst_b),
	.pins(pins),
	.cfg_we(cfg_we_b),
	.cfg_sel(cfg_sel),
	.cfg_compare(cfg_compare),
	.cfg_cycles(cfg_cycles),
	.cfg_pin(cfg_pin),
	.cfg_capture(cfg_capture),
	.cfg_write(cfg_write),
	.cfg_group(cfg_group),
	.cfg_sr(cfg_sr),
	.cfg_any(cfg_any),
	.cfg_seek(cfg_seek),
	.cfg_follow(cfg_follow),
	.cfg_main_cycles(cfg_main_cycles),
	.cfg_wait_end(cfg_wait_end),
	.cfg_ack(cfg_ack),
	.cfg_end_pattern(cfg_end_pattern),
	.cfg_pin_b(cfg_pin_b),
	.cfg_pair(cfg_pair),
	.cfg_invert(cfg_invert),
	.cfg_error(cfg_error),
	.run(run_b),
	.run_mode(run_mode),
	.halt(halt_b),
	.host_we(ch_we_b),
	.host_wdata(ch_wdata_b),
	.line_config(line_b),
	.clock_config(clock_b),
	.out_config(out_b),
	.sym_we(sym_we_b),
	.sym_sel(sym_sel),
	.host_ready(ch_ready_b),
	.host_valid(host_valid_b),
	.host_len(host_len_b),
	.host_data(host_data_b),
	.host_full(host_full_b),
	.armed(armed_b),
	.data_out(data_out_b),
	.data_oe(data_oe_b),
	.pair_out(pair_out_b),
	.pair_oe(pair_oe_b),
	.clock_out(clock_out_b),
	.clock_oe(clock_oe_b),
	.select_out(select_out_b)
);

// Chain A's received data into chain B's host FIFO when chain A's OUT bit 0 is set, and the reverse.
forward_path forward_ab (
	.fwd(out_a[0]),
	.src_valid(host_valid_a),
	.src_len(host_len_a),
	.src_data(host_data_a),
	.src_ready(ch_ready_a),
	.ret_valid(ret_valid_a),
	.ret_len(ret_len_a),
	.ret_data(ret_data_a),
	.ret_ready(host_ready_a),
	.host_we(host_we_b),
	.host_wdata(host_wdata),
	.dst_full(host_full_b),
	.dst_active(rst_b && !halt_b),
	.dst_we(ch_we_b),
	.dst_wdata(ch_wdata_b)
);

forward_path forward_ba (
	.fwd(out_b[0]),
	.src_valid(host_valid_b),
	.src_len(host_len_b),
	.src_data(host_data_b),
	.src_ready(ch_ready_b),
	.ret_valid(ret_valid_b),
	.ret_len(ret_len_b),
	.ret_data(ret_data_b),
	.ret_ready(host_ready_b),
	.host_we(host_we_a),
	.host_wdata(host_wdata),
	.dst_full(host_full_a),
	.dst_active(rst_a && !halt_a),
	.dst_we(ch_we_a),
	.dst_wdata(ch_wdata_a)
);

return_path #(
	.RATIO_WIDTH(RATIO_WIDTH)
) returner (
	.clk(clk),
	.rst_n(rst_n),
	.clk_ratio(tx_ratio),
	.a_valid(ret_valid_a),
	.a_len(ret_len_a),
	.a_data(ret_data_a),
	.b_valid(ret_valid_b),
	.b_len(ret_len_b),
	.b_data(ret_data_b),
	.events(events),
	.qspi_mode(link_qspi),
	.link_take(qspi_take),
	.a_ready(host_ready_a),
	.b_ready(host_ready_b),
	.tx_serial(tx_serial),
	.byte_avail(byte_avail),
	.byte_data(byte_data)
);

endmodule
