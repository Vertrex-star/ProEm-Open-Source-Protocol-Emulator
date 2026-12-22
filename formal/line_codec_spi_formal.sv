// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/line_codec_spi_formal.sv
// Module: line_codec_spi_formal
// Type: Formal harness (SymbiYosys)
// Hierarchy: line_codec_spi_formal
// Submodules: line_codec
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves the line codec as an SPI controller (CLOCK GENERATE, push-pull, not I2C), for every data stream, all
// four SPI modes, both drive modes and every divider. Stated from the device's side of the wires: on each edge the mode
// samples on, MOSI is the next queued bit; there is one clock pulse per bit and none without one; each half is DIV clocks.
// Reads: the chip clocks one bit at a time with MOSI released, and reads the pins once per bit, at the sampling edge.
// =============================================================================

module line_codec_spi_formal (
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
	.pair_out(pair_out),
	.pair_oe(pair_oe),
	.clock_out(clock_out),
	.clock_oe(clock_oe),
	.select_out(select_out)
);

// Settings, held for the whole trace.
logic inv;
logic idleClock;
logic [1:0] sampleEdge;
logic [21:0] div;
logic always_on;
logic idleData;
logic leading;
logic [15:0] lineLast;
logic [31:0] clockLast;
logic [7:0] outLast;
logic started;

assign inv = line_config[12];
assign idleClock = clock_config[27];
assign sampleEdge = clock_config[29:28];
assign div = clock_config[21:0];
assign always_on = (out_config[7:6] == 2'd3);
assign idleData = out_config[5];
// The device samples on the first edge of the pulse (CPHA 0) or on the second (CPHA 1).
assign leading = (sampleEdge == 2'd0) ? !idleClock : ((sampleEdge == 2'd1) ? idleClock : 1'b1);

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
	assume (clock_config[31:30] == 2'd2);
	assume (sampleEdge <= 2'd2);
	assume (line_config[15:13] == 3'd0 && line_config[6:3] == 4'd0);
	assume (out_config[7:6] == 2'd1 || out_config[7:6] == 2'd3);
	assume (!out_config[2] && !out_config[3]);
	assume (div >= 22'd2);
	assume (tx_len >= 4'd1 && tx_len <= 4'd8);
end

// Reference: accepted bits in a queue; one slot of two halves, DIV clocks each, per bit written or read.
typedef enum logic [1:0] {R_IDLE, R_WRITE, R_READ} refState;
refState slot;
refState slotLast;
logic [15:0] queue;
logic [4:0] queued;
logic [21:0] count;
logic second;
logic bitNow;
logic held;
logic packet;
logic closing;
logic accepted;
logic [15:0] entryBits;
logic lastClock;
logic slotEnd;
logic takeBit;

assign accepted = tx_valid && tx_ready;
assign entryBits = {8'd0, tx_data} & ((16'd1 << tx_len) - 16'd1);
assign lastClock = (count == div - 1'b1);
assign slotEnd = (slot != R_IDLE) && second && lastClock;
assign takeBit = (queued != 5'd0) && ((slot == R_IDLE) || (slot == R_WRITE && slotEnd));

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		slot <= R_IDLE;
		slotLast <= R_IDLE;
		queue <= '0;
		queued <= '0;
		count <= '0;
		second <= 1'b0;
		bitNow <= 1'b0;
		held <= 1'b0;
		packet <= 1'b0;
		closing <= 1'b0;
	end else begin
		slotLast <= slot;
		queue <= (takeBit ? (queue >> 1) : queue) | (accepted ? (entryBits << (queued - {4'd0, takeBit})) : 16'd0);
		queued <= queued - {4'd0, takeBit} + (accepted ? {1'b0, tx_len} : 5'd0);
		if (slot == R_IDLE && queued == 5'd0 && closing) begin
			closing <= 1'b0;
			packet <= 1'b0;
		end else if (frame_mark || halt) begin
			closing <= 1'b1;
		end
		if (slot == R_WRITE && slotEnd) begin
			held <= bitNow;
		end
		if (takeBit) begin
			slot <= R_WRITE;
			bitNow <= queue[0];
			packet <= 1'b1;
			count <= '0;
			second <= 1'b0;
		end else if (slot == R_IDLE) begin
			if (listen && !closing) begin
				slot <= R_READ;
			end
		end else if (slotEnd) begin
			slot <= R_IDLE;
			count <= '0;
			second <= 1'b0;
		end else if (lastClock) begin
			second <= 1'b1;
			count <= '0;
		end else begin
			count <= count + 1'b1;
		end
	end
end

// The device: a shift register clocked by the SCK pad alone. It must collect the accepted bits in order.
logic clockPad;
logic clockWas;
logic dataWas;
logic oeWas;
logic rising;
logic falling;
logic sampling;
logic [16:0] owed;
logic [4:0] owedCount;
logic popped;

assign clockPad = clock_out;
assign rising = clockPad && !clockWas;
assign falling = !clockPad && clockWas;
assign sampling = (sampleEdge == 2'd0) ? rising : ((sampleEdge == 2'd1) ? falling : (clockPad != clockWas && clockPad != idleClock));
assign popped = sampling && (slotLast == R_WRITE);

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		clockWas <= idleClock;
		dataWas <= 1'b0;
		oeWas <= 1'b0;
		owed <= '0;
		owedCount <= '0;
	end else begin
		clockWas <= clockPad;
		dataWas <= data_out;
		oeWas <= data_oe;
		owed <= (popped ? (owed >> 1) : owed) | (accepted ? ({1'b0, entryBits} << (owedCount - {4'd0, popped})) : 17'd0);
		owedCount <= owedCount - {4'd0, popped} + (accepted ? {1'b0, tx_len} : 5'd0);
	end
end

logic tickDue;

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		tickDue <= 1'b0;
	end else begin
		tickDue <= (slot != R_IDLE) && second && (leading ? (count == 22'd0) : lastClock);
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
logic peek_tick;
logic peek_busy;
logic [7:0] nextMasked;
logic [7:0] shiftMasked;
logic [4:0] codecQueued;
logic [15:0] codecQueue;
logic waiting;

assign nextMasked = peek_next & ((8'd1 << peek_nextlen) - 8'd1);
assign shiftMasked = (peek_shift >> 1) & ((8'd1 << (peek_left - 4'd1)) - 8'd1);
assign codecQueued = ((peek_state == 3'd1) ? {1'b0, peek_left} - 5'd1 : 5'd0) + (peek_nextvalid ? {1'b0, peek_nextlen} : 5'd0);
assign codecQueue = ((peek_state == 3'd1) ? {8'd0, shiftMasked} : 16'd0)
	| (peek_nextvalid ? ({8'd0, nextMasked} << ((peek_state == 3'd1) ? peek_left - 4'd1 : 4'd0)) : 16'd0);
// The bit on the wire has not been sampled yet.
assign waiting = (slot == R_WRITE) && (leading ? (!second || count == 22'd0) : 1'b1);
`endif

always_comb begin
	if (started && rst_n) begin
		// What the device sees.
		assert (clock_oe);
		if (popped) begin
			assert (owedCount != 5'd0);
			assert (dataWas == (owed[0] ^ inv) && oeWas);
			assert (data_out == (owed[0] ^ inv) || (!always_on && !leading && !data_oe));
		end
		// The clock: idle between bits, otherwise one pulse per bit, each half DIV clocks.
		assert (clock_out == ((slot != R_IDLE && second) ? !idleClock : idleClock));
		// MOSI, every clock of a bit: the bit itself, or, when the second edge samples, the previous bit until the first edge.
		if (slot == R_WRITE) begin
			assert (data_oe);
			assert (data_out == (((leading || second) ? bitNow : held) ^ inv));
		end
		// The chip lets go of the line while it reads (DRIVE sending), or holds the idle level (DRIVE always).
		if (slot == R_READ) begin
			assert (always_on ? (data_oe && data_out == (idleData ^ inv)) : !data_oe);
		end
		if (slot == R_IDLE && !always_on) begin
			assert (!data_oe);
		end
		if (slot == R_IDLE && always_on) begin
			assert (data_out == ((packet ? held : idleData) ^ inv));
		end
		// One read of the pins per bit: one clock after a first edge that samples, or on a second edge that does.
		assert (tick == tickDue);
		assert (view == pins);
		// The device is selected whenever the clock or MOSI is in use.
		if (slot != R_IDLE) begin
			assert (select_out == out_config[1]);
		end

`ifndef MUTATION
		// Helper invariants for k-induction.
		assert (slot == R_IDLE || slot == R_WRITE || slot == R_READ);
		assert (peek_drop == 2'd0 && !peek_stuffing && !peek_busy);
		assert (peek_state == 3'd0 || peek_state == 3'd1 || peek_state == 3'd2);
		assert ((peek_state == 3'd1) == (slot == R_WRITE));
		assert ((peek_state == 3'd2) == (slot == R_READ));
		assert (peek_packet == packet && peek_end == closing && peek_tick == tickDue);
		assert (peek_phase == second || slot == R_IDLE);
		assert (codecQueued == queued && codecQueue == queue);
		assert (queue >> queued == 16'd0);
		assert (!peek_nextvalid || (peek_nextlen >= 4'd1 && peek_nextlen <= 4'd8));
		assert (slot != R_IDLE || (count == 22'd0 && !second));
		assert (slot == R_IDLE || (count < div && peek_count == count));
		assert (peek_hold == held);
		if (slot == R_WRITE) begin
			assert (packet && peek_send == bitNow && peek_shift[0] == bitNow && peek_left >= 4'd1 && peek_left <= 4'd8);
		end
		// The device is owed the queue, plus the bit on the wire until it is sampled.
		if (slot != R_IDLE && count != 22'd0) begin
			assert (clockWas == clock_out && slotLast == slot);
		end
		if (slot != R_IDLE && second && count == 22'd0) begin
			assert (clockWas == idleClock && slotLast == slot);
		end
		if (slot == R_IDLE || (!second && count == 22'd0)) begin
			assert ((clockWas == !idleClock) == (slotLast != R_IDLE));
		end
		if (slotLast == R_WRITE && (slot != R_WRITE || (!second && count == 22'd0))) begin
			assert (dataWas == (held ^ inv) && oeWas && packet);
		end
		if (slot == R_WRITE && (second || count != 22'd0)) begin
			assert (oeWas && dataWas == (((leading || (second && count != 22'd0)) ? bitNow : held) ^ inv) || (second && count == 22'd0 && oeWas && dataWas == ((leading ? bitNow : held) ^ inv)));
		end
		if (leading) begin
			assert (owedCount == queued + {4'd0, waiting});
			assert (owed == (waiting ? {queue, bitNow} : {1'b0, queue}));
		end else if (slotLast == R_WRITE && (slot != R_WRITE || (!second && count == 22'd0))) begin
			// The last bit's second edge is on the pad now.
			assert (owedCount == queued + {4'd0, slot == R_WRITE} + 5'd1);
			assert (owed == ((slot == R_WRITE) ? {queue[14:0], bitNow, held} : {queue, held}));
		end else begin
			assert (owedCount == queued + {4'd0, slot == R_WRITE});
			assert (owed == ((slot == R_WRITE) ? {queue, bitNow} : {1'b0, queue}));
		end
		assert (queued <= 5'd15);
`endif
	end
end

always_comb begin
	if (started && rst_n && div == 22'd2) begin
		cover (popped && leading && idleClock && owedCount == 5'd3);
		cover (popped && !leading && !idleClock && owedCount == 5'd3);
		cover (tick && slotLast == R_READ && !leading && packet);
		cover (slot == R_READ && packet && queued == 5'd4);
		cover (slot == R_IDLE && !packet && slotLast == R_IDLE && held && always_on);
	end
end

endmodule
