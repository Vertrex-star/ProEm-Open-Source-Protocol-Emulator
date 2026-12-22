// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/line_codec_data_formal.sv
// Module: line_codec_data_formal
// Type: Formal harness (SymbiYosys)
// Hierarchy: line_codec_data_formal
// Submodules: line_codec
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves what the line codec sends and what it decodes on a timed line (ASYNC or RECOVER), for every data
// stream, line code, stuffing length and divider. The reference keeps the bits that were on the wire and applies the rule as
// the standards state it: the bit after N equal bits (CAN) or N ones (USB) is a stuff bit. The codec instead counts runs.
// SEND_CHECK: every clock of every bit on the pads, the held level between entries, and the end of packet.
// Otherwise: every decoded bit, every dropped stuff bit and every stuff error, for an arbitrary waveform on the pins.
// =============================================================================

module line_codec_data_formal (
	input logic clk,
	input logic rst_n,
	input logic [7:0] pins,
	input logic [15:0] line_config,
	input logic [31:0] clock_config,
	input logic [7:0] out_config,
	input logic frame_mark,
	input logic halt,
	input logic tx_valid,
	input logic [3:0] tx_len,
	input logic [7:0] tx_data
);

logic tx_ready;
logic tick;
logic code_error;
logic data_out;
logic data_oe;
logic pair_out;
logic pair_oe;
logic [7:0] view;

line_codec dut (
	.clk(clk),
	.rst_n(rst_n),
	.pins(pins),
	.line_config(line_config),
	.clock_config(clock_config),
	.out_config(out_config),
	.listen(1'b0),
	.line_free(1'b1),
	.in_frame(1'b1),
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
	.code_error(code_error),
	.strict_tx(),
	.tx_mismatch(),
	.i2c_target(),
	.i2c_start(),
	.i2c_stop(),
	.data_out(data_out),
	.data_oe(data_oe),
	.pair_out(pair_out),
	.pair_oe(pair_oe),
	.clock_out(),
	.clock_oe(),
	.select_out()
);

// Settings, held for the whole trace.
logic [2:0] code;
logic inv;
logic stuffAny;
logic [3:0] stuffLen;
logic [21:0] div;
logic [21:0] half;
logic manchester;
logic nrzi;
logic pairCode;
logic [15:0] lineLast;
logic [31:0] clockLast;
logic [7:0] outLast;
logic started;

assign code = line_config[15:13];
assign inv = line_config[12];
assign stuffAny = line_config[7];
assign stuffLen = line_config[6:3];
assign div = clock_config[21:0];
assign half = div >> 1;
assign manchester = (code == 3'd3) || (code == 3'd4);
assign nrzi = (code == 3'd1) || (code == 3'd2);
assign pairCode = (code == 3'd2);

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
	assume (clock_config[30]);
	assume (code <= 3'd4);
	assume (div >= 22'd2 && div < 22'h100000);
	assume (!(stuffAny && stuffLen == 4'd1));
	assume (!out_config[2]);
	assume (tx_len >= 4'd1 && tx_len <= 4'd8);
end

// The bits that were on the wire since the packet began, newest in bit 0, stuff bits included.
logic [14:0] wireBits;
logic [3:0] wireCount;
logic [14:0] lastN;
logic allOnes;
logic allZeros;
logic stuffDue;

assign lastN = (15'd1 << stuffLen) - 15'd1;
assign allOnes = (wireBits & lastN) == lastN;
assign allZeros = (wireBits & lastN) == 15'd0;
assign stuffDue = (stuffLen != 4'd0) && (wireCount >= stuffLen) && (allOnes || (stuffAny && allZeros));

`ifdef SEND_CHECK

// Reference transmitter: a queue of accepted bits, one bit slot of DIV clocks at a time.
typedef enum logic [1:0] {R_IDLE, R_BIT, R_END} refState;
refState slot;
logic [15:0] queue;
logic [4:0] queued;
logic [23:0] count;
logic bitNow;
logic isStuff;
logic lineLevel;
logic packet;
logic closing;
logic accepted;
logic [15:0] entryBits;
logic lastClock;
logic takeBit;
logic nextBit;
logic nextStuff;
logic slotNext;
logic [23:0] endTotal;
logic [23:0] div24;
logic expected;
logic endLow;
logic [14:0] wireAfter;
logic [3:0] countAfter;
logic dueAfter;

assign div24 = {2'd0, div};
assign accepted = tx_valid && tx_ready;
assign entryBits = {8'd0, tx_data} & ((16'd1 << tx_len) - 16'd1);
assign lastClock = (count == div24 - 1'b1);
assign wireAfter = {wireBits[13:0], bitNow};
assign countAfter = (wireCount == 4'd15) ? 4'd15 : wireCount + 1'b1;
assign dueAfter = (stuffLen != 4'd0) && (countAfter >= stuffLen) && (((wireAfter & lastN) == lastN) || (stuffAny && ((wireAfter & lastN) == 15'd0)));
assign endTotal = (manchester || pairCode) ? ({div24[22:0], 1'b0} + div24) : {div24[22:0], 1'b0};
assign slotNext = (slot == R_BIT) ? (lastClock && (dueAfter || queued != 5'd0)) : (slot == R_IDLE && queued != 5'd0);
assign nextStuff = (slot == R_BIT) && dueAfter;
assign nextBit = nextStuff ? (stuffAny ? !bitNow : 1'b0) : queue[0];
assign takeBit = slotNext && !nextStuff;

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		slot <= R_IDLE;
		queue <= '0;
		queued <= '0;
		count <= '0;
		bitNow <= 1'b0;
		isStuff <= 1'b0;
		lineLevel <= 1'b0;
		packet <= 1'b0;
		closing <= 1'b0;
		wireBits <= '0;
		wireCount <= '0;
	end else begin
		queue <= (takeBit ? (queue >> 1) : queue) | (accepted ? (entryBits << (queued - {4'd0, takeBit})) : 16'd0);
		queued <= queued - {4'd0, takeBit} + (accepted ? {1'b0, tx_len} : 5'd0);
		// A second mark on the clock that closes a packet belongs to the same packet: nothing can be queued in between.
		if (slot == R_IDLE && queued == 5'd0 && closing) begin
			closing <= 1'b0;
		end else if (frame_mark || halt) begin
			closing <= 1'b1;
		end
		if (slotNext) begin
			slot <= R_BIT;
			count <= '0;
			bitNow <= nextBit;
			isStuff <= nextStuff;
			packet <= 1'b1;
			// NRZI: a 0 changes the level, a 1 keeps it, starting from the idle level.
			lineLevel <= (packet ? lineLevel : 1'b0) ^ !nextBit;
		end else if (slot == R_BIT && lastClock) begin
			slot <= R_IDLE;
			count <= '0;
		end else if (slot == R_IDLE && closing && packet) begin
			count <= '0;
			if (out_config[3]) begin
				slot <= R_END;
			end else begin
				packet <= 1'b0;
			end
		end else if (slot == R_END && count == endTotal - 1'b1) begin
			slot <= R_IDLE;
			packet <= 1'b0;
			count <= '0;
		end else if (slot != R_IDLE) begin
			count <= count + 1'b1;
		end
		if (slot == R_BIT && lastClock) begin
			wireBits <= wireAfter;
			wireCount <= countAfter;
		end else if (slotNext && !packet) begin
			wireBits <= '0;
			wireCount <= '0;
		end
	end
end

// The level each code puts on the line in this clock of the bit.
always_comb begin
	case (code)
		3'd1, 3'd2: expected = lineLevel;
		3'd3: expected = (count < {2'd0, half}) ? !bitNow : bitNow;
		3'd4: expected = (count < {2'd0, half}) ? bitNow : !bitNow;
		default: expected = bitNow;
	endcase
end

// USB end of packet: both lines low for two bit times, then idle (J) for one. Otherwise high.
assign endLow = pairCode && (count < {div24[22:0], 1'b0});

logic [2:0] peek_state;
logic [21:0] peek_count;
logic [7:0] peek_shift;
logic [3:0] peek_left;
logic [7:0] peek_next;
logic [3:0] peek_nextlen;
logic peek_nextvalid;
logic peek_send;
logic peek_stuffing;
logic [3:0] peek_run;
logic peek_runvalue;
logic peek_packet;
logic peek_end;
logic peek_nrzi;
logic peek_hold;
logic [1:0] peek_step;
logic [1:0] peek_drop;
logic [15:0] codecQueue;
logic [4:0] codecQueued;
logic [3:0] run;
logic [7:0] nextMasked;
logic [7:0] shiftMasked;

assign nextMasked = peek_next & ((8'd1 << peek_nextlen) - 8'd1);
// While a bit is on the wire the codec still holds it in its shifter, unless the bit is a stuff bit.
assign shiftMasked = (peek_shift >> !peek_stuffing) & ((8'd1 << (peek_left - {3'd0, !peek_stuffing})) - 8'd1);
assign codecQueued = ((peek_state == 3'd1) ? {1'b0, peek_left} - {4'd0, !peek_stuffing} : 5'd0) + (peek_nextvalid ? {1'b0, peek_nextlen} : 5'd0);
assign codecQueue = ((peek_state == 3'd1) ? {8'd0, shiftMasked} : 16'd0)
	| (peek_nextvalid ? ({8'd0, nextMasked} << ((peek_state == 3'd1) ? peek_left - {3'd0, !peek_stuffing} : 4'd0)) : 16'd0);

// Length of the run at the end of the wire bits.
always_comb begin
	run = 4'd0;
	for (int k = 0; k < 15; k++) begin
		if (run == k[3:0] && k[3:0] < wireCount && (stuffAny ? (wireBits[k] == wireBits[0]) : wireBits[k])) begin
			run = k[3:0] + 4'd1;
		end
	end
end

always_comb begin
	if (started && rst_n) begin
		// The property: the pads.
		if (slot == R_BIT) begin
			if (out_config[7:6] == 2'd1 || out_config[7:6] == 2'd3) begin
				assert (data_oe && data_out == (expected ^ inv));
				if (out_config[4]) begin
					assert (pair_oe && pair_out == !(expected ^ inv));
				end
			end
			if (out_config[7:6] == 2'd2) begin
				assert (!data_out && data_oe == !(expected ^ inv));
			end
		end
		if (slot == R_END && (out_config[7:6] == 2'd1 || out_config[7:6] == 2'd3)) begin
			assert (data_oe && data_out == (endLow ? 1'b0 : (!pairCode ^ inv)));
			if (out_config[4]) begin
				assert (pair_oe && pair_out == (endLow ? 1'b0 : !(!pairCode ^ inv)));
			end
		end
		// Between entries of one packet the line holds its last level (a Manchester line with an end of packet waits high).
		if (slot == R_IDLE && packet && (out_config[7:6] == 2'd1 || out_config[7:6] == 2'd3)) begin
			assert (data_oe && data_out == (((manchester && out_config[3]) ? 1'b1 : (nrzi ? lineLevel : (code == 3'd4 ? !bitNow : bitNow))) ^ inv));
		end
		if (slot == R_IDLE && !packet && out_config[7:6] == 2'd1) begin
			assert (!data_oe && !pair_oe);
		end

`ifndef MUTATION
		// Helper invariants for k-induction: the codec's registers against the reference's.
		assert (slot == R_IDLE || slot == R_BIT || slot == R_END);
		assert (peek_drop == 2'd0);
		assert (peek_state == 3'd0 || peek_state == 3'd1 || peek_state == 3'd6);
		assert ((peek_state == 3'd1) == (slot == R_BIT));
		assert ((peek_state == 3'd6) == (slot == R_END));
		assert (peek_packet == packet);
		assert (peek_end == closing);
		assert (codecQueued == queued && codecQueue == queue);
		assert (queue >> queued == 16'd0);
		assert (!peek_nextvalid || (peek_nextlen >= 4'd1 && peek_nextlen <= 4'd8));
		assert (slot == R_IDLE || packet);
		assert (slot != R_IDLE || count == 24'd0);
		if (slot == R_BIT) begin
			assert (packet && count < div24 && {2'd0, peek_count} == count);
			assert (peek_send == bitNow && peek_stuffing == isStuff);
			assert (peek_left <= 4'd8 && (isStuff || peek_left >= 4'd1));
			assert (isStuff || peek_shift[0] == bitNow);
			assert (isStuff == stuffDue);
			assert (!isStuff || bitNow == (stuffAny ? !wireBits[0] : 1'b0));
		end
		if (slot == R_IDLE && packet) begin
			assert (!stuffDue);
			assert (peek_hold == ((manchester && out_config[3]) ? 1'b1 : (nrzi ? lineLevel : (code == 3'd4 ? !bitNow : bitNow))));
		end
		if (packet && slot != R_END) begin
			assert (peek_nrzi == lineLevel);
			assert (stuffLen == 4'd0 || run <= stuffLen);
			assert (stuffLen == 4'd0 || peek_run == run);
			assert (stuffLen == 4'd0 || wireCount == 4'd0 || !stuffAny || peek_runvalue == wireBits[0]);
			assert (stuffLen == 4'd0 || wireCount != 4'd0 || peek_run == 4'd0);
		end
		if (slot == R_IDLE && packet) begin
			assert (wireCount != 4'd0 && wireBits[0] == bitNow);
		end
		if (slot == R_END) begin
			assert (packet && out_config[3] && count < endTotal);
			assert (peek_step <= 2'd1 && (peek_step == 2'd0 || pairCode));
			assert (count == {2'd0, peek_count} + ((peek_step == 2'd1) ? {div24[22:0], 1'b0} : 24'd0));
			assert (peek_step == 2'd1 || !pairCode || count < {div24[22:0], 1'b0});
		end else begin
			assert (peek_step == 2'd0);
		end
`endif
	end
end

always_comb begin
	if (started && rst_n && div == 22'd2) begin
		cover (slot == R_BIT && isStuff && stuffAny && stuffLen == 4'd5 && wireCount == 4'd10);
		cover (slot == R_BIT && isStuff && !stuffAny && stuffLen == 4'd6 && pairCode);
		cover (slot == R_END && pairCode && count == endTotal - 1'b1);
		cover (slot == R_END && code == 3'd3 && count == endTotal - 1'b1);
		cover (slot == R_IDLE && packet && queued == 5'd0 && wireCount == 4'd8);
	end
end

`else

// Reference receiver. The codec's sample strobe says when a bit is read (where an NRZ line is sampled is proven by the
// sample task); what each sample means is worked out here, from the pins.
logic peek_strobe;
logic peek_last;
logic peek_skip;
logic [3:0] peek_run;
logic peek_runvalue;
logic peek_packet;
logic peek_nextvalid;
logic [2:0] peek_state;
logic lineNow;
logic otherNow;
logic both;
logic levelLast;
logic raw;
logic broken;
logic expectTick;
logic expectBit;
logic expectError;
logic [3:0] run;

assign lineNow = pins[line_config[10:8]] ^ inv;
assign otherNow = pins[line_config[2:0]];
// Pair line: both low (SE0) or both high (SE1) is no bit, and ends the run.
assign both = pairCode && ((lineNow ^ inv) == otherNow);
assign raw = (code == 3'd4) ? !lineNow : (nrzi ? (lineNow == levelLast) : lineNow);

always_comb begin
	assume (!tx_valid);
end

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		levelLast <= 1'b0;
		wireBits <= '0;
		wireCount <= '0;
		broken <= 1'b0;
		expectTick <= 1'b0;
		expectBit <= 1'b0;
		expectError <= 1'b0;
	end else begin
		expectTick <= 1'b0;
		expectError <= 1'b0;
		if (peek_strobe) begin
			levelLast <= both ? 1'b0 : lineNow;
			if (both) begin
				wireBits <= '0;
				wireCount <= '0;
				broken <= 1'b0;
			end else begin
				wireBits <= {wireBits[13:0], raw};
				wireCount <= (wireCount == 4'd15) ? 4'd15 : wireCount + 1'b1;
				if (stuffDue) begin
					// The bit after N equal bits must be the opposite one; it is never passed on.
					expectError <= !broken && (raw == wireBits[0]);
					broken <= broken || (raw == wireBits[0]);
				end else begin
					expectTick <= 1'b1;
					expectBit <= raw;
				end
			end
		end
	end
end

always_comb begin
	run = 4'd0;
	for (int k = 0; k < 15; k++) begin
		if (run == k[3:0] && k[3:0] < wireCount && (stuffAny ? (wireBits[k] == wireBits[0]) : wireBits[k])) begin
			run = k[3:0] + 4'd1;
		end
	end
end

always_comb begin
	if (started && rst_n) begin
		// The property. After a stuff error the frame is over (the chain aborts), so the check stops until the line is reset.
		if (!broken) begin
			assert (tick == expectTick);
			assert (!tick || view[line_config[10:8]] == expectBit);
			assert (!code_error);
		end
		if (expectError) begin
			assert (code_error && !tick);
		end
`ifndef MUTATION
		// Helper invariants for k-induction.
		assert (peek_state == 3'd0 && !peek_packet && !peek_nextvalid);
		if (!manchester) begin
			assert (peek_last == levelLast);
		end
		assert (!expectError || broken);
		if (!broken && stuffLen != 4'd0) begin
			assert (run <= stuffLen);
			assert (peek_run == run);
			assert (peek_skip == stuffDue);
			assert (wireCount == 4'd0 ? !peek_runvalue || !stuffAny : (peek_runvalue == wireBits[0]));
		end
		if (stuffLen == 4'd0) begin
			assert (!peek_skip && !broken);
		end
`endif
	end
end

always_comb begin
	if (started && rst_n && div == 22'd2) begin
		cover (code_error);
		cover (stuffDue && stuffAny && stuffLen == 4'd5 && peek_strobe && wireCount == 4'd10 && !broken);
		cover (stuffDue && !stuffAny && stuffLen == 4'd6 && pairCode && peek_strobe && !broken);
		cover (tick && code == 3'd3 && wireCount == 4'd6);
	end
end

`endif

endmodule
