// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/line_codec_target_formal.sv
// Module: line_codec_target_formal
// Type: Formal harness (SymbiYosys)
// Hierarchy: line_codec_target_formal
// Submodules: line_codec
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves the line codec sending and reading on someone else's clock (CLOCK SYNC): an SPI target, or an I2C target
// with OUT I2C. The clock pin is arbitrary: any timing, any number of edges. Proven: at every sampling edge the chip sees, the
// line holds the next queued bit; a bit stays until the other edge; each bit is sampled exactly once (for SPI, if it was
// ready before its sampling edge); an I2C target moves SDA only while it sees SCL low, never drives it high, and lets go
// after the last bit; START and STOP are reported exactly when SDA moves while SCL is high.
// Times are as the chip sees the pins, three clocks after the pads.
// =============================================================================

module line_codec_target_formal (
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
	input logic tx_valid,
	input logic [3:0] tx_len,
	input logic [7:0] tx_data
);

logic tx_ready;
logic tick;
logic [7:0] view;
logic data_out;
logic data_oe;
logic clock_oe;
logic i2c_target;
logic i2c_start;
logic i2c_stop;

line_codec dut (
	.clk(clk),
	.rst_n(rst_n),
	.pins(pins),
	.line_config(line_config),
	.clock_config(clock_config),
	.out_config(out_config),
	.listen(listen),
	.line_free(line_free),
	.in_frame(in_frame),
	.frame_mark(frame_mark),
	.halt(halt),
	.tx_cancel(1'b0),
	.tx_valid(tx_valid),
	.tx_len(tx_len),
	.tx_data(tx_data),
	.two_pins(1'b0),
	.tx_two(8'd0),
	.tx_ready(tx_ready),
	.tx_done(),
	.view(view),
	.tick(tick),
	.end_tick(),
	.code_error(),
	.strict_tx(),
	.tx_mismatch(),
	.i2c_target(i2c_target),
	.i2c_start(i2c_start),
	.i2c_stop(i2c_stop),
	.data_out(data_out),
	.data_oe(data_oe),
	.pair_out(),
	.pair_oe(),
	.clock_out(),
	.clock_oe(clock_oe),
	.select_out()
);

logic inv;
logic i2c;
logic openDrain;
logic onFalling;
logic [15:0] lineLast;
logic [31:0] clockLast;
logic [7:0] outLast;
logic started;

assign inv = line_config[12];
assign i2c = out_config[2];
assign openDrain = (out_config[7:6] == 2'd2);
assign onFalling = clock_config[28];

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
	assume (clock_config[31:29] == 3'd0);
	assume (line_config[15:13] == 3'd0 && line_config[6:3] == 4'd0);
	assume (out_config[7:6] != 2'd0 && !out_config[3]);
	assume (!i2c || (openDrain && !onFalling && !inv));
	assume (tx_len >= 4'd1 && tx_len <= 4'd8);
end

// The clock as the chip sees it.
logic clockSeen;
logic clockWas;
logic sdaSeen;
logic sdaWas;
logic sampleEdge;
logic otherEdge;

assign clockSeen = pins[clock_config[26:24]];
assign sdaSeen = pins[line_config[10:8]];
assign sampleEdge = onFalling ? (!clockSeen && clockWas) : (clockSeen && !clockWas);
assign otherEdge = onFalling ? (clockSeen && !clockWas) : (!clockSeen && clockWas);

// Reference: a queue of accepted bits; a bit goes on the line and stays there until the edge that is not sampled on.
logic writing;
logic [15:0] queue;
logic [4:0] queued;
logic bitNow;
logic held;
logic packet;
logic closing;
logic accepted;
logic [15:0] entryBits;
logic takeBit;
logic inTime;
logic [1:0] samples;
logic lineLevel;
logic levelWas;

assign accepted = tx_valid && tx_ready;
assign entryBits = {8'd0, tx_data} & ((16'd1 << tx_len) - 16'd1);
assign takeBit = (queued != 5'd0) && (writing ? otherEdge : (!i2c || otherEdge));
assign lineLevel = openDrain ? !data_oe : data_out;

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		clockWas <= 1'b0;
		sdaWas <= 1'b1;
		levelWas <= 1'b1;
		writing <= 1'b0;
		queue <= '0;
		queued <= '0;
		bitNow <= 1'b0;
		held <= 1'b0;
		packet <= 1'b0;
		closing <= 1'b0;
		inTime <= 1'b0;
		samples <= '0;
	end else begin
		clockWas <= clockSeen;
		sdaWas <= sdaSeen;
		levelWas <= lineLevel;
		queue <= (takeBit ? (queue >> 1) : queue) | (accepted ? (entryBits << (queued - {4'd0, takeBit})) : 16'd0);
		queued <= queued - {4'd0, takeBit} + (accepted ? {1'b0, tx_len} : 5'd0);
		if (!writing && queued == 5'd0 && closing) begin
			closing <= 1'b0;
			packet <= 1'b0;
		end else if (!writing && i2c && !otherEdge && closing) begin
			// An I2C target may still have an entry waiting for SCL to fall: the codec closes the packet first.
			closing <= 1'b0;
			packet <= 1'b0;
		end else if (frame_mark || halt) begin
			closing <= 1'b1;
		end
		if (writing && otherEdge) begin
			held <= bitNow;
		end
		if (takeBit) begin
			writing <= 1'b1;
			bitNow <= queue[0];
			packet <= 1'b1;
			// The clock is at the level before the sampling edge, so that edge is still to come.
			inTime <= (clockSeen == onFalling);
			samples <= '0;
		end else if (writing && otherEdge) begin
			writing <= 1'b0;
		end
		if (writing && sampleEdge && samples != 2'd3) begin
			samples <= samples + 1'b1;
		end
	end
end

`ifndef MUTATION
logic [2:0] peek_state;
logic [7:0] peek_shift;
logic [3:0] peek_left;
logic [7:0] peek_next;
logic [3:0] peek_nextlen;
logic peek_nextvalid;
logic peek_send;
logic peek_stuffing;
logic peek_packet;
logic peek_end;
logic peek_hold;
logic [1:0] peek_drop;
logic peek_clock;
logic peek_sda;
logic [7:0] nextMasked;
logic [7:0] shiftMasked;
logic [4:0] codecQueued;
logic [15:0] codecQueue;

assign nextMasked = peek_next & ((8'd1 << peek_nextlen) - 8'd1);
assign shiftMasked = (peek_shift >> 1) & ((8'd1 << (peek_left - 4'd1)) - 8'd1);
assign codecQueued = (writing ? {1'b0, peek_left} - 5'd1 : 5'd0) + (peek_nextvalid ? {1'b0, peek_nextlen} : 5'd0);
assign codecQueue = (writing ? {8'd0, shiftMasked} : 16'd0) | (peek_nextvalid ? ({8'd0, nextMasked} << (writing ? peek_left - 4'd1 : 4'd0)) : 16'd0);
`endif

always_comb begin
	if (started && rst_n) begin
		// The clock belongs to the other side.
		assert (!clock_oe);
		// A bit, for as long as it is on the line.
		if (writing) begin
			assert (openDrain ? (!data_out && data_oe == !(bitNow ^ inv)) : (data_oe && data_out == (bitNow ^ inv)));
		end
		// Each bit is sampled once: always on I2C, and on SPI when it was there before its sampling edge.
		assert (!i2c || !writing || inTime);
		if (writing && otherEdge && inTime) begin
			assert (samples == 2'd1);
		end
		// Reading: one tick per sampling edge, with the pins as they are.
		assert (tick == sampleEdge && view == pins);
		// I2C: SDA moves only while SCL is seen low, is never driven high, and is released when there is nothing to send.
		assert (i2c_target == i2c);
		if (i2c) begin
			assert (!data_out);
			assert (lineLevel == levelWas || !clockWas);
			assert (writing || !data_oe);
			assert (i2c_start == (sdaWas && !sdaSeen && clockSeen && clockWas));
			assert (i2c_stop == (!sdaWas && sdaSeen && clockSeen && clockWas));
		end
		// SPI, after the last bit: the line keeps its level until the frame closes, then idles (or is let go).
		if (!i2c && !writing && !openDrain) begin
			assert (packet ? (data_oe && data_out == (held ^ inv)) : (data_out == (out_config[5] ^ inv) && data_oe == out_config[7]));
		end

`ifndef MUTATION
		// Helper invariants for k-induction.
		assert (peek_drop == 2'd0 && !peek_stuffing && peek_clock == clockWas && peek_sda == sdaWas);
		assert (peek_state == (writing ? 3'd1 : 3'd0));
		assert (peek_packet == packet && peek_end == closing && peek_hold == held);
		assert (codecQueued == queued && codecQueue == queue && (queue >> queued) == 16'd0);
		assert (!peek_nextvalid || (peek_nextlen >= 4'd1 && peek_nextlen <= 4'd8));
		if (writing) begin
			assert (packet && peek_send == bitNow && peek_shift[0] == bitNow && peek_left >= 4'd1 && peek_left <= 4'd8);
			assert (!inTime || samples == {1'b0, clockWas != onFalling});
		end
		if (i2c && lineLevel != levelWas) begin
			assert (!clockWas);
		end
`endif
	end
end

always_comb begin
	if (started && rst_n) begin
		cover (i2c && writing && otherEdge && !bitNow && queued == 5'd2);
		cover (i2c_start && packet);
		cover (i2c_stop && !writing && packet);
		cover (!i2c && !openDrain && onFalling && writing && otherEdge && inTime && queued == 5'd3);
		cover (!i2c && writing && otherEdge && !inTime);
	end
end

endmodule
