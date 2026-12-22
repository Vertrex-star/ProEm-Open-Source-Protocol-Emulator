// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/line_codec_formal.sv
// Module: line_codec_formal
// Type: Formal harness (SymbiYosys)
// Hierarchy: line_codec_formal
// Submodules: line_codec
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves the line codec's entry accounting against a reference count, with every line, clock and output setting
// left free: every accepted entry gets exactly one tx_done, including entries dropped by cancels. Also proves the output
// enables follow DRIVE and open drain. On an NRZ line with a timed clock (ASYNC or RECOVER), every sample is taken where the
// line has held its level for at least half a bit, and never on the clock of an edge.
// =============================================================================

module line_codec_formal (
	input logic clk,
	input logic rst_n,
	input logic [7:0] pins,
	input logic [15:0] line_config,
	input logic [31:0] clock_config,
	input logic [7:0] out_config,
	input logic listen,
	input logic frame_mark,
	input logic halt,
	input logic tx_cancel,
	input logic tx_valid,
	input logic [3:0] tx_len,
	input logic [7:0] tx_data
);

logic tx_ready;
logic tx_done;
logic [7:0] view;
logic tick;
logic end_tick;
logic code_error;
logic strict_tx;
logic tx_mismatch;
logic i2c_target;
logic i2c_start;
logic i2c_stop;
logic data_out;
logic data_oe;
logic pair_out;
logic pair_oe;
logic clock_out;
logic clock_oe;
logic select_out;

line_codec dut (
	.clk(clk),
	.rst_n(rst_n),
	.pins(pins),
	.line_config(line_config),
	.clock_config(clock_config),
	.out_config(out_config),
	.listen(listen),
	.line_free(1'b1),
	.in_frame(1'b0),
	.frame_mark(frame_mark),
	.halt(halt),
	.tx_cancel(tx_cancel),
	.tx_valid(tx_valid),
	.tx_len(tx_len),
	.tx_data(tx_data),
	.two_pins(1'b0),
	.tx_two(8'd0),
	.tx_ready(tx_ready),
	.tx_done(tx_done),
	.view(view),
	.tick(tick),
	.end_tick(end_tick),
	.code_error(code_error),
	.strict_tx(strict_tx),
	.tx_mismatch(tx_mismatch),
	.i2c_target(i2c_target),
	.i2c_start(i2c_start),
	.i2c_stop(i2c_stop),
	.data_out(data_out),
	.data_oe(data_oe),
	.pair_out(pair_out),
	.pair_oe(pair_oe),
	.clock_out(clock_out),
	.clock_oe(clock_oe),
	.select_out(select_out)
);

logic started;
// Receive sampling, read by the .sby script (connect after flatten).
logic peek_strobe;
logic peek_prev;
logic [21:0] peek_rx;
// The sampled line and its edges, worked out here from the pins and LINE (PIN_A, INV), not read from the codec.
logic lineNow;
logic linePrev;
logic peek_edge;
assign lineNow = pins[line_config[10:8]] ^ line_config[12];
assign peek_edge = lineNow != linePrev;
logic peek_nrz_timed;
// ASYNC or RECOVER clock, and a line code other than Manchester or Thomas.
assign peek_nrz_timed = clock_config[30] && (line_config[15:13] != 3'd3) && (line_config[15:13] != 3'd4);
logic [21:0] peek_half;
assign peek_half = clock_config[21:0] >> 1;
logic [22:0] sinceEdge;
// Position in the bit cell: clocks since the last edge, modulo DIV (DIV clocks per bit, the cell starting at the edge).
logic [21:0] cellPos;
logic clean;
logic [15:0] lineLast;
logic [31:0] clockLast;
logic cfgSame;
assign cfgSame = (line_config == lineLast) && (clock_config == clockLast);
logic [3:0] outstanding;
logic [1:0] quiet;
logic accepted;
logic active;

assign accepted = tx_valid && tx_ready;
assign active = (select_out == out_config[1]);

initial assume (!rst_n);
initial started = 1'b0;

always_ff @(posedge clk) begin
	started <= 1'b1;
	if (started) begin
		assume (rst_n);
	end
end

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		outstanding <= '0;
		quiet <= '0;
	end else begin
		outstanding <= outstanding + {3'd0, accepted} - {3'd0, tx_done};
		if (active) begin
			quiet <= '0;
		end else if (quiet != 2'd3) begin
			quiet <= quiet + 1'b1;
		end
	end
end

// Clocks since the last edge on the sampled line; clean while the line and clock settings have not changed since that edge.
always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		sinceEdge <= '0;
		cellPos <= '0;
		clean <= 1'b0;
		linePrev <= 1'b0;
		lineLast <= '0;
		clockLast <= '0;
	end else begin
		lineLast <= line_config;
		clockLast <= clock_config;
		linePrev <= lineNow;
		if (peek_edge) begin
			sinceEdge <= 23'd1;
			cellPos <= 22'd1;
			clean <= peek_nrz_timed && cfgSame;
		end else begin
			if (sinceEdge != 23'h7FFFFF) begin
				sinceEdge <= sinceEdge + 1'b1;
			end
			cellPos <= (cellPos >= clock_config[21:0] - 1'b1) ? 22'd0 : cellPos + 1'b1;
			if (!cfgSame) begin
				clean <= 1'b0;
			end
		end
	end
end

always_comb begin
	if (started && rst_n) begin
`ifdef SAMPLE_CHECK
		// The bit count restarts on an edge and otherwise counts up or wraps to 0, so it never exceeds the clocks since the edge.
		if (clean) begin
			assert ({1'b0, peek_rx} <= sinceEdge);
		end
		// Helper invariants for k-induction: the codec's previous line level is the one kept here, and its bit timer is the
		// position in the cell.
		assert (peek_prev == linePrev);
		if (clean) begin
			assert (clockLast[30] && (lineLast[15:13] != 3'd3) && (lineLast[15:13] != 3'd4));
			assert (peek_rx == cellPos);
		end
		if (peek_nrz_timed && peek_strobe && clean && cfgSame && peek_half != 22'd0) begin
			assert (!peek_edge);
			assert (sinceEdge >= {1'b0, peek_half});
		end
		// And exactly: a sample in the middle of every bit cell after the edge (position half, then every DIV clocks), none
		// elsewhere, so no bit is skipped or read twice.
		if (peek_nrz_timed && clean && cfgSame && peek_half != 22'd0) begin
			assert (peek_strobe == ((cellPos == peek_half) && !peek_edge));
		end
`else
		assert (outstanding <= 4'd4);
		assert (!(tx_done && outstanding == 4'd0));
		if (quiet == 2'd3 && !active) begin
			assert (outstanding == 4'd0);
		end
		if (out_config[7:6] == 2'd0) begin
			assert (!data_oe && !pair_oe && !clock_oe);
		end
		if (out_config[7:6] == 2'd2) begin
			assert (!data_out && !clock_out);
		end
		if (clock_oe) begin
			assert (clock_config[31:30] == 2'd2);
		end
`endif
	end
end

always_comb begin
	if (started && rst_n) begin
		cover (outstanding == 4'd2 && tx_cancel);
`ifdef SAMPLE_CHECK
		cover (peek_nrz_timed && peek_strobe && clean && sinceEdge == 23'd5 && peek_half == 22'd5);
`endif
		cover (tx_done && clock_config[31:30] == 2'd1 && line_config[15:13] == 3'd3);
		cover (tx_done && clock_config[31:30] == 2'd2 && out_config[2]);
	end
end

endmodule
