// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/line_codec_two_formal.sv
// Module: line_codec_two_formal
// Type: Formal harness (SymbiYosys)
// Hierarchy: line_codec_two_formal
// Submodules: line_codec (two copies)
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves the second pin of a two-pin line (v0.8) by comparison. Codec "both" sends one stream on its data pin and
// another on its pair pin. Codec "one" is an ordinary codec, two-pin mode off, given the second stream as its data. Everything
// else is the same and free. The pair pin of "both" always equals the data pin of "one", so the first pin's proofs hold for the
// second; and what "both" does on its data pin, and when, does not depend on the second stream.
// =============================================================================

module line_codec_two_formal (
	input logic clk,
	input logic rst_n,
	input logic [7:0] pins,
	input logic [15:0] line_config,
	input logic [31:0] clock_config,
	input logic [7:0] out_config,
	input logic listen,
	input logic line_free,
	input logic in_frame,
	input logic frame_mark,
	input logic halt,
	input logic tx_cancel,
	input logic tx_valid,
	input logic [3:0] tx_len,
	input logic [7:0] tx_data,
	input logic [7:0] tx_two
);

logic readyBoth;
logic readyOne;
logic readyFirst;
logic doneBoth;
logic doneOne;
logic doneFirst;
logic dataBoth;
logic dataOne;
logic dataFirst;
logic pairBoth;
logic oeBoth;
logic oeFirst;

line_codec both (.clk(clk), .rst_n(rst_n), .pins(pins), .line_config(line_config), .clock_config(clock_config), .out_config(out_config),
	.listen(listen), .line_free(line_free), .in_frame(in_frame), .frame_mark(frame_mark), .halt(halt), .tx_cancel(tx_cancel),
	.tx_valid(tx_valid), .tx_len(tx_len), .tx_data(tx_data), .two_pins(1'b1), .tx_two(tx_two), .tx_ready(readyBoth), .tx_done(doneBoth),
	.view(), .tick(), .end_tick(), .code_error(), .strict_tx(), .tx_mismatch(), .i2c_target(), .i2c_start(), .i2c_stop(),
	.data_out(dataBoth), .data_oe(oeBoth), .pair_out(pairBoth), .pair_oe(), .clock_out(), .clock_oe(), .select_out());

// The second stream on an ordinary codec's data pin
line_codec one (.clk(clk), .rst_n(rst_n), .pins(pins), .line_config(line_config), .clock_config(clock_config), .out_config(out_config),
	.listen(listen), .line_free(line_free), .in_frame(in_frame), .frame_mark(frame_mark), .halt(halt), .tx_cancel(tx_cancel),
	.tx_valid(tx_valid), .tx_len(tx_len), .tx_data(tx_two), .two_pins(1'b0), .tx_two(8'd0), .tx_ready(readyOne), .tx_done(doneOne),
	.view(), .tick(), .end_tick(), .code_error(), .strict_tx(), .tx_mismatch(), .i2c_target(), .i2c_start(), .i2c_stop(),
	.data_out(dataOne), .data_oe(), .pair_out(), .pair_oe(), .clock_out(), .clock_oe(), .select_out());

// The first stream on an ordinary codec
line_codec first (.clk(clk), .rst_n(rst_n), .pins(pins), .line_config(line_config), .clock_config(clock_config), .out_config(out_config),
	.listen(listen), .line_free(line_free), .in_frame(in_frame), .frame_mark(frame_mark), .halt(halt), .tx_cancel(tx_cancel),
	.tx_valid(tx_valid), .tx_len(tx_len), .tx_data(tx_data), .two_pins(1'b0), .tx_two(8'd0), .tx_ready(readyFirst), .tx_done(doneFirst),
	.view(), .tick(), .end_tick(), .code_error(), .strict_tx(), .tx_mismatch(), .i2c_target(), .i2c_start(), .i2c_stop(),
	.data_out(dataFirst), .data_oe(oeFirst), .pair_out(), .pair_oe(), .clock_out(), .clock_oe(), .select_out());

logic started;
logic [15:0] lineLast;
logic [31:0] clockLast;
logic [7:0] outLast;
initial assume (!rst_n);
initial started = 1'b0;

always_ff @(posedge clk) begin
	started <= 1'b1;
	lineLast <= line_config;
	clockLast <= clock_config;
	outLast <= out_config;
	if (started) begin
		assume (rst_n);
		assume (line_config == lineLast && clock_config == clockLast && out_config == outLast);
	end
end

always_comb begin
	// Two-pin lines: plain NRZ, not inverted, no stuffing, no end of packet, no I2C, push-pull; entries of 1 to 8 levels
	assume (line_config[15:12] == 4'd0 && line_config[6:3] == 4'd0);
	assume (out_config[3:2] == 2'd0 && out_config[7:6] != 2'd2);
	assume (tx_len >= 4'd1 && tx_len <= 4'd8);
end

`ifndef MUTATION
logic [2:0] peek_both_state;
logic [21:0] peek_both_txCount;
logic [1:0] peek_both_step;
logic [1:0] peek_both_dropCount;
logic peek_both_nextValid;
logic [3:0] peek_both_nextLen;
logic [3:0] peek_both_shiftLeft;
logic peek_both_stuffing;
logic peek_both_phaseB;
logic peek_both_packetActive;
logic peek_both_endPending;
logic peek_both_i2cBusy;
logic peek_both_prevClock;
logic [7:0] peek_both_nextData;
logic [7:0] peek_both_shiftData;
logic peek_both_sendBit;
logic peek_both_holdLevel;
logic [7:0] peek_both_nextTwo;
logic [7:0] peek_both_shiftTwo;
logic peek_both_sendTwo;
logic peek_both_holdTwo;
logic [2:0] peek_one_state;
logic [21:0] peek_one_txCount;
logic [1:0] peek_one_step;
logic [1:0] peek_one_dropCount;
logic peek_one_nextValid;
logic [3:0] peek_one_nextLen;
logic [3:0] peek_one_shiftLeft;
logic peek_one_stuffing;
logic peek_one_phaseB;
logic peek_one_packetActive;
logic peek_one_endPending;
logic peek_one_i2cBusy;
logic peek_one_prevClock;
logic [7:0] peek_one_nextData;
logic [7:0] peek_one_shiftData;
logic peek_one_sendBit;
logic peek_one_holdLevel;
logic [2:0] peek_first_state;
logic [21:0] peek_first_txCount;
logic [1:0] peek_first_step;
logic [1:0] peek_first_dropCount;
logic peek_first_nextValid;
logic [3:0] peek_first_nextLen;
logic [3:0] peek_first_shiftLeft;
logic peek_first_stuffing;
logic peek_first_phaseB;
logic peek_first_packetActive;
logic peek_first_endPending;
logic peek_first_i2cBusy;
logic peek_first_prevClock;
logic [7:0] peek_first_nextData;
logic [7:0] peek_first_shiftData;
logic peek_first_sendBit;
logic peek_first_holdLevel;
`endif

always_comb begin
	if (started && rst_n) begin
		assert (pairBoth == dataOne);
		assert (dataBoth == dataFirst && oeBoth == oeFirst);
		assert (readyBoth == readyOne && readyBoth == readyFirst && doneBoth == doneOne && doneBoth == doneFirst);
`ifndef MUTATION
		// Helper invariants for k-induction: the copies move together
		assert (peek_both_state == peek_one_state && peek_both_state == peek_first_state);
		assert (peek_both_txCount == peek_one_txCount && peek_both_txCount == peek_first_txCount);
		assert (peek_both_step == peek_one_step && peek_both_step == peek_first_step);
		assert (peek_both_dropCount == peek_one_dropCount && peek_both_dropCount == peek_first_dropCount);
		assert (peek_both_nextValid == peek_one_nextValid && peek_both_nextValid == peek_first_nextValid);
		assert (peek_both_nextLen == peek_one_nextLen && peek_both_nextLen == peek_first_nextLen);
		assert (peek_both_shiftLeft == peek_one_shiftLeft && peek_both_shiftLeft == peek_first_shiftLeft);
		assert (peek_both_stuffing == peek_one_stuffing && peek_both_stuffing == peek_first_stuffing);
		assert (peek_both_phaseB == peek_one_phaseB && peek_both_phaseB == peek_first_phaseB);
		assert (peek_both_packetActive == peek_one_packetActive && peek_both_packetActive == peek_first_packetActive);
		assert (peek_both_endPending == peek_one_endPending && peek_both_endPending == peek_first_endPending);
		assert (peek_both_i2cBusy == peek_one_i2cBusy && peek_both_i2cBusy == peek_first_i2cBusy);
		assert (peek_both_prevClock == peek_one_prevClock && peek_both_prevClock == peek_first_prevClock);
		assert (peek_both_nextData == peek_first_nextData && peek_both_nextTwo == peek_one_nextData);
		assert (peek_both_shiftData == peek_first_shiftData && peek_both_shiftTwo == peek_one_shiftData);
		assert (peek_both_sendBit == peek_first_sendBit && peek_both_sendTwo == peek_one_sendBit);
		assert (peek_both_holdLevel == peek_first_holdLevel && peek_both_holdTwo == peek_one_holdLevel);
		assert (!peek_both_stuffing && !peek_both_i2cBusy);
		assert (!peek_both_nextValid || (peek_both_nextLen >= 4'd1 && peek_both_nextLen <= 4'd8));
		assert (peek_both_state <= 3'd2);   // idle, a bit, or a read: the others belong to I2C and end of packet
`endif
	end
end

always_comb begin
	if (started && rst_n) begin
		cover (oeBoth && pairBoth && !dataBoth && doneBoth && tx_valid);
		cover (oeBoth && !pairBoth && dataBoth && out_config[7:6] == 2'd1);
		cover (clock_config[31:30] == 2'd2 && oeBoth && doneBoth && pairBoth);
		cover (clock_config[31:30] == 2'd0 && oeBoth && doneBoth && pairBoth);
	end
end

endmodule
