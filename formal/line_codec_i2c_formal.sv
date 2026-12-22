// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/line_codec_i2c_formal.sv
// Module: line_codec_i2c_formal
// Type: Formal harness (SymbiYosys)
// Hierarchy: line_codec_i2c_formal
// Submodules: line_codec
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves the line codec as an I2C controller (CLOCK GENERATE, open drain, OUT I2C) on a shared two-wire bus,
// for every data stream, any amount of clock stretching and every divider from 4. The bus is modelled: each wire is low if
// the chip or the device pulls it low, and the chip sees it through its input pipeline, three clocks late. Proven: every bit
// is on SDA when SCL rises, in order; SDA changes only while SCL is low, except in START, repeated START and STOP, which come
// exactly where the entries ask; each step lasts DIV clocks, counted from when SCL is seen high; one read of SDA per bit.
// The device keeps two rules of the I2C specification: it only starts to hold SCL low while SCL is already low, and it only
// changes SDA while SCL is low.
// =============================================================================

module line_codec_i2c_formal (
	input logic clk,
	input logic rst_n,
	input logic [7:0] other_pins,
	input logic device_scl,
	input logic device_sda,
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
logic [7:0] pins;
logic data_out;
logic data_oe;
logic clock_out;
logic clock_oe;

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
	.i2c_target(),
	.i2c_start(),
	.i2c_stop(),
	.data_out(data_out),
	.data_oe(data_oe),
	.pair_out(),
	.pair_oe(),
	.clock_out(clock_out),
	.clock_oe(clock_oe),
	.select_out()
);

logic [21:0] div;
logic [2:0] sdaPin;
logic [2:0] sclPin;
logic leading;
logic [15:0] lineLast;
logic [31:0] clockLast;
logic [7:0] outLast;
logic started;

assign div = clock_config[21:0];
assign sdaPin = line_config[10:8];
assign sclPin = clock_config[26:24];
// SDA is read once SCL is seen high (EDGE rising), or at the end of the high half (EDGE falling).
assign leading = (clock_config[29:28] != 2'd1);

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
	assume (clock_config[31:30] == 2'd2 && clock_config[29:28] != 2'd3);
	assume (line_config[15:12] == 4'd0 && line_config[6:3] == 4'd0);
	assume (out_config[7:6] == 2'd2 && out_config[2] && !out_config[3]);
	assume (div >= 22'd4);
	assume (sdaPin != sclPin);
	assume (tx_len <= 4'd8);
end

// The bus.
logic chipSda;
logic chipScl;
logic scl;
logic sda;
logic sclWas;
logic sdaWas;
logic scl2;
logic sda2;
logic scl3;
logic sda3;
logic chipSdaWas;
logic deviceSdaWas;

assign chipSda = !data_oe;
assign chipScl = !clock_oe;
assign scl = chipScl && device_scl;
assign sda = chipSda && device_sda;

always_comb begin
	pins = other_pins;
	pins[sdaPin] = sda3;
	pins[sclPin] = scl3;
	assume (device_scl || !sclWas);
	assume (device_sda == deviceSdaWas || !scl);
end

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		{sclWas, scl2, scl3} <= 3'b111;
		{sdaWas, sda2, sda3} <= 3'b111;
		chipSdaWas <= 1'b1;
		deviceSdaWas <= 1'b1;
	end else begin
		{sclWas, scl2, scl3} <= {scl, sclWas, scl2};
		{sdaWas, sda2, sda3} <= {sda, sdaWas, sda2};
		chipSdaWas <= chipSda;
		deviceSdaWas <= device_sda;
	end
end

// Reference: what the bus should be doing. Steps last DIV clocks; a step that waits for SCL counts from when it is seen high.
typedef enum logic [2:0] {R_IDLE, R_WRITE, R_READ, R_START, R_REPEAT, R_STOP} refState;
refState slot;
refState slotLast;
logic [1:0] part;
logic [15:0] queue;
logic [4:0] queued;
logic [21:0] count;
logic bitNow;
logic held;
logic packet;
logic closing;
logic busy;
logic repeatDue;
logic accepted;
logic [15:0] entryBits;
logic waits;
logic partEnd;
logic lastPart;
logic slotEnd;
logic takeBit;

assign accepted = tx_valid && tx_ready;
assign entryBits = {8'd0, tx_data} & ((16'd1 << tx_len) - 16'd1);
assign waits = (part == 2'd1) && (slot == R_WRITE || slot == R_READ || slot == R_REPEAT || slot == R_STOP);
assign partEnd = (slot != R_IDLE) && (count == div - 1'b1) && (!waits || scl3);
assign lastPart = (part == ((slot == R_REPEAT) ? 2'd3 : ((slot == R_STOP) ? 2'd2 : 2'd1)));
assign slotEnd = partEnd && lastPart;
assign takeBit = (queued != 5'd0) && ((slot == R_IDLE && busy) || (slot == R_WRITE && slotEnd));

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		slot <= R_IDLE;
		slotLast <= R_IDLE;
		part <= '0;
		queue <= '0;
		queued <= '0;
		count <= '0;
		bitNow <= 1'b0;
		held <= 1'b0;
		packet <= 1'b0;
		closing <= 1'b0;
		busy <= 1'b0;
		repeatDue <= 1'b0;
	end else begin
		slotLast <= slot;
		queue <= (takeBit ? (queue >> 1) : queue) | (accepted ? (entryBits << (queued - {4'd0, takeBit})) : 16'd0);
		queued <= queued - {4'd0, takeBit} + (accepted ? {1'b0, tx_len} : 5'd0);
		if (accepted && tx_len == 4'd0) begin
			repeatDue <= 1'b1;
		end
		if (frame_mark || halt) begin
			closing <= 1'b1;
		end
		if (slot == R_WRITE && slotEnd) begin
			held <= bitNow;
		end
		if (slot != R_IDLE) begin
			count <= (partEnd || (waits && !scl3)) ? 22'd0 : count + 1'b1;
			part <= slotEnd ? 2'd0 : part + {1'b0, partEnd};
		end
		if (takeBit) begin
			slot <= R_WRITE;
			bitNow <= queue[0];
			packet <= 1'b1;
		end else if (slotEnd) begin
			slot <= R_IDLE;
			if (slot == R_START) begin
				busy <= 1'b1;
			end
			if (slot == R_REPEAT) begin
				repeatDue <= 1'b0;
			end
			if (slot == R_STOP) begin
				busy <= 1'b0;
				packet <= 1'b0;
			end
		end else if (slot == R_IDLE) begin
			if (repeatDue) begin
				if (busy) begin
					slot <= R_REPEAT;
				end else begin
					repeatDue <= 1'b0;
				end
			end else if (queued != 5'd0) begin
				slot <= R_START;
			end else if (listen && !closing && busy) begin
				slot <= R_READ;
			end else if (closing) begin
				closing <= 1'b0;
				if (busy) begin
					slot <= R_STOP;
				end else begin
					packet <= 1'b0;
				end
			end
		end
	end
end

// The two wires, step by step.
logic wantScl;
logic wantSda;

always_comb begin
	case (slot)
		R_WRITE: {wantScl, wantSda} = {part == 2'd1, bitNow};
		R_READ: {wantScl, wantSda} = {part == 2'd1, 1'b1};
		R_START: {wantScl, wantSda} = {part == 2'd0, 1'b0};
		R_REPEAT: {wantScl, wantSda} = {part == 2'd1 || part == 2'd2, part < 2'd2};
		R_STOP: {wantScl, wantSda} = {part != 2'd0, part == 2'd2};
		default: {wantScl, wantSda} = {!busy, packet ? held : 1'b1};
	endcase
end

// A device on the bus, from the wires alone: it takes a bit on every rise of SCL, and sees START and STOP.
logic sclRise;
logic isBit;
logic sawStart;
logic sawStop;
logic [16:0] owed;
logic [4:0] owedCount;
logic popped;
logic wireBit;
logic unread;

assign sclRise = scl && !sclWas;
assign isBit = (slot == R_WRITE) || (slot == R_READ);
assign popped = sclRise && (slot == R_WRITE);
assign sawStart = scl && sclWas && chipSdaWas && !chipSda;
assign sawStop = scl && sclWas && !chipSdaWas && chipSda;

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		owed <= '0;
		owedCount <= '0;
		wireBit <= 1'b0;
		unread <= 1'b0;
	end else begin
		owed <= (popped ? (owed >> 1) : owed) | (accepted ? ({1'b0, entryBits} << (owedCount - {4'd0, popped})) : 17'd0);
		owedCount <= owedCount - {4'd0, popped} + (accepted ? {1'b0, tx_len} : 5'd0);
		if (sclRise) begin
			wireBit <= sda;
		end
		unread <= (sclRise && isBit) || (unread && !tick);
	end
end

`ifndef MUTATION
logic [2:0] peek_state;
logic [21:0] peek_count;
logic [7:0] peek_shift;
logic [3:0] peek_left;
logic [7:0] peek_next;
logic [3:0] peek_nextlen;
logic peek_nextvalid;
logic peek_send;
logic peek_stuffing;
logic peek_phase;
logic peek_packet;
logic peek_end;
logic peek_hold;
logic [1:0] peek_drop;
logic [1:0] peek_step;
logic peek_tick;
logic peek_busy;
logic [7:0] nextMasked;
logic [7:0] shiftMasked;
logic [4:0] codecQueued;
logic [15:0] codecQueue;
logic waiting;
logic tickDue;

assign nextMasked = peek_next & ((8'd1 << peek_nextlen) - 8'd1);
assign shiftMasked = (peek_shift >> 1) & ((8'd1 << (peek_left - 4'd1)) - 8'd1);
assign codecQueued = ((peek_state == 3'd1) ? {1'b0, peek_left} - 5'd1 : 5'd0) + (peek_nextvalid ? {1'b0, peek_nextlen} : 5'd0);
assign codecQueue = ((peek_state == 3'd1) ? {8'd0, shiftMasked} : 16'd0)
	| (peek_nextvalid ? ({8'd0, nextMasked} << ((peek_state == 3'd1) ? peek_left - 4'd1 : 4'd0)) : 16'd0);
// The bit on the wire has not met a rise of SCL yet.
assign waiting = (slot == R_WRITE) && !(part == 2'd1 && sclWas);

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		tickDue <= 1'b0;
	end else begin
		tickDue <= isBit && part == 2'd1 && scl3 && (leading ? (count == 22'd0) : (count == div - 1'b1));
	end
end
`endif

always_comb begin
	if (started && rst_n) begin
		// Open drain: neither wire is ever driven high.
		assert (!data_out && !clock_out);
		// Every step, on both wires.
		assert (chipScl == wantScl);
		assert (chipSda == wantSda);
		// The device receives the queued bits in order: SDA already holds the bit when SCL rises, and holds it while SCL is high.
		if (popped) begin
			assert (owedCount != 5'd0);
			assert (chipSda == owed[0] && chipSdaWas == owed[0]);
		end
		// The rule of the bus: SDA moves while SCL is high only to make a START, a repeated START or a STOP.
		if (scl && chipSda != chipSdaWas) begin
			assert (sclWas);
			assert (chipSda ? (slot == R_STOP && part == 2'd2) : (slot == R_START || (slot == R_REPEAT && part == 2'd2)));
		end
		// And each of those is really seen on the wires.
		if (slot == R_START && slotLast == R_IDLE) begin
			assert (sawStart);
		end
		if (slot == R_REPEAT && part == 2'd2 && count == 22'd0) begin
			assert (sawStart);
		end
		if (slot == R_STOP && part == 2'd2 && count == 22'd0) begin
			assert (sawStop);
		end
		// Reading: once per bit, after SCL rose, and the value is the one that was on SDA when it did.
		if (tick) begin
			assert (unread && scl3 && view[sdaPin] == wireBit);
		end
		if (sclRise) begin
			assert (!unread);
		end

`ifndef MUTATION
		// Helper invariants for k-induction.
		assert (slot <= R_STOP);
		assert (peek_drop == 2'd0 && !peek_stuffing && peek_busy == busy);
		assert (peek_state == ((slot == R_WRITE) ? 3'd1 : ((slot == R_READ) ? 3'd2 : ((slot == R_START) ? 3'd3 :
			((slot == R_REPEAT) ? 3'd4 : ((slot == R_STOP) ? 3'd5 : 3'd0))))));
		assert (peek_packet == packet && peek_end == closing && peek_hold == held && peek_tick == tickDue);
		assert (!isBit || (peek_phase == part[0] && !part[1]));
		assert (isBit || slot == R_IDLE || peek_step == part);
		assert (slot != R_START || !part[1]);
		assert (slot != R_STOP || part != 2'd3);
		assert (slot != R_IDLE || (part == 2'd0 && count == 22'd0));
		assert (slot == R_IDLE || (count < div && peek_count == count));
		assert (codecQueued == queued && codecQueue == queue && (queue >> queued) == 16'd0);
		assert (!peek_nextvalid || peek_nextlen <= 4'd8);
		assert (repeatDue == (peek_nextvalid && peek_nextlen == 4'd0));
		assert (slot != R_REPEAT || (repeatDue && busy && queued == 5'd0));
		assert (slot != R_START || (!busy && queued != 5'd0 && !repeatDue && !packet));
		assert (busy || !packet);
		assert (busy || slot == R_IDLE || slot == R_START);
		if (slot == R_WRITE) begin
			assert (packet && peek_send == bitNow && peek_shift[0] == bitNow && peek_left >= 4'd1 && peek_left <= 4'd8);
		end
		// SCL as the chip sees it, in terms of the step.
		if (slot != R_IDLE && !wantScl) begin
			assert (count < 22'd1 || !sclWas);
			assert (count < 22'd2 || !scl2);
			assert (count < 22'd3 || !scl3);
		end
		if (waits) begin
			assert (!scl3 || scl2);
			assert (!scl2 || sclWas);
			assert (count == 22'd0 || scl3);
		end
		if ((slot == R_IDLE && !busy) || (slot == R_START && part == 2'd0) || (part == 2'd2)) begin
			assert (sclWas && scl2 && scl3);
		end
		assert (slotLast == slot || (count == 22'd0 && part == 2'd0));
		assert (!(slot == R_START && part == 2'd0 && slotLast == R_IDLE) || count == 22'd0);
		assert (!(slot == R_START && slotLast != R_START) || slotLast == R_IDLE);
		// SDA one clock ago.
		if (slot == R_IDLE && !busy) begin
			assert (chipSdaWas);
		end
		if (slot == R_START && part == 2'd0) begin
			assert (chipSdaWas == (slotLast == R_IDLE));
		end
		if (slot != R_IDLE && count != 22'd0) begin
			assert (chipSdaWas == wantSda);
		end
		if (waits && count == 22'd0) begin
			assert (chipSdaWas == wantSda);
		end
		if (part == 2'd2 && count == 22'd0) begin
			assert (chipSdaWas == !wantSda);
		end
		// What the device is owed and what is still to be read.
		assert (owedCount == queued + {4'd0, waiting});
		assert (owed == (waiting ? {queue, bitNow} : {1'b0, queue}));
		assert (queued <= 5'd15);
		if (isBit && part == 2'd1) begin
			assert (unread == (sclWas && !(leading && (count > 22'd1 || (count == 22'd1 && !tickDue)))));
			assert (!tickDue || (leading && count == 22'd1));
			assert (!(leading && count == 22'd1) || tickDue);
		end else begin
			assert (unread == tickDue);
			assert (!tickDue || (!leading && count == 22'd0 && (slot == R_IDLE || (slot == R_WRITE && part == 2'd0))));
		end
		// SDA does not move while SCL is high, so the pipeline still holds the value it had at the rise.
		if (isBit && part == 2'd1 && sclWas) begin
			assert (sdaWas == wireBit && deviceSdaWas == (sdaWas || !wantSda ? deviceSdaWas : 1'b0));
			assert (!wantSda || deviceSdaWas == wireBit);
			assert (wantSda || !wireBit);
			assert (!scl2 || sda2 == wireBit);
			assert (!scl3 || sda3 == wireBit);
		end
		if (tickDue && !leading) begin
			assert (sclWas && scl2 && scl3 && sda3 == wireBit);
		end
`endif
	end
end

always_comb begin
	if (started && rst_n && div == 22'd4) begin
		cover (popped && owedCount == 5'd1 && !chipSda);
		cover (sawStart && slot == R_REPEAT);
		cover (sawStop && queued != 5'd0);
		cover (tick && slot == R_READ && !view[sdaPin]);
		cover (slot == R_WRITE && part == 2'd1 && !device_scl && !scl3 && !sclWas && count == 22'd0 && queued == 5'd3);
	end
end

endmodule
