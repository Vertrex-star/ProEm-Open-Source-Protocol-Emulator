// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: src/core/symbol_coder.sv
// Module: symbol_coder
// Type: RTL, core
// Hierarchy: tt_um_vertrex_star_proem > protocol_emulator > emulator_channel > symbol_coder
// Submodules: none
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Programmable line codes (v0.8). Sits between the line codec, which then runs as plain NRZ with one bit per line
// level, and the frame chain. Sending: a table of 8 states turns each data bit into 0 to 8 line levels and the next state.
// Receiving: a table of 16 states turns each line level into nothing, a data bit or a code error, and the next state. A frame
// can open with raw levels (its first entries, and on receive its START pattern) and close with a fixed tail of levels.
// A line can also be two pins that change together, four levels in all, which a resistor or two or a line driver turns into
// voltages: three-level codes such as AMI and MLT-3, four-level ones such as 2B1Q, and two-wire codes such as data-strobe.
// With both directions off, the reset state, every output is wired straight to its input.
// =============================================================================

module symbol_coder (
	input logic clk,
	input logic rst_n,
	// Table and mode writes: cfg_sel 0 SYMTX, 1 SYMRX, 2 SYMSET
	input logic cfg_we,
	input logic [1:0] cfg_sel,
	input logic [7:0] cfg_one,
	input logic [7:0] cfg_two,
	input logic [7:0] cfg_three,
	input logic generating,
	// From the frame chain and the dispatcher
	input logic in_frame,
	input logic line_free,
	input logic cancel,
	input logic mark_in,
	input logic halt_in,
	input logic send_valid,
	input logic [3:0] send_len,
	input logic [7:0] send_data,
	output logic send_ready,
	output logic send_done,
	// To the line codec
	output logic mark_out,
	output logic halt_out,
	output logic tx_valid,
	output logic [3:0] tx_len,
	output logic [7:0] tx_data,
	output logic two_pins,
	output logic [7:0] tx_two,
	input logic tx_ready,
	input logic tx_done,
	// Received levels in, received bits out
	input logic [2:0] pin,
	input logic [2:0] pin_two,
	input logic [7:0] level_view,
	input logic level_tick,
	input logic level_error,
	output logic [7:0] view,
	output logic tick,
	output logic code_error
);

// Mode (SYMSET)
logic txOn;
logic rxOn;
logic rxAlways;
logic twoPins;
logic [3:0] tailLen;
logic [7:0] tailLevels;
logic [2:0] rawEntries;

// Send table: next state, number of levels, levels (first one in bit 0)
logic [14:0] txTable [0:15];
// Receive table: error, output (none, one bit or two), next state. Two-pin lines read it as 8 states of four levels each.
logic [7:0] rxTable [0:31];

logic holding;
logic holdRaw;
logic [3:0] holdLen;
logic [7:0] holdData;
logic [2:0] txState;
logic [2:0] rawSent;
logic markPending;
logic sentLevels;
logic [14:0] txRow;
logic [3:0] rowLen;
logic lastBit;
logic silent;
logic silentStall;
logic groupValid;
logic groupTaken;
logic tailValid;
logic tailTaken;
logic advance;
logic accept;
logic markNow;

// The codec holds up to two groups of levels. Each carries the number of entries that end with it.
logic [1:0] groups;
logic [1:0] endsOld;
logic [1:0] endsNew;
logic [1:0] stale;
logic groupDone;
logic [1:0] endsNow;
logic [3:0] owed;
logic [3:0] owedNext;
logic [1:0] groupEnds;

logic rxActive;
logic decoding;
logic [3:0] rxState;
logic [4:0] rxIndex;
logic [7:0] rxRow;
logic rxTick;
logic rxBit;
logic rxBad;
logic [1:0] rxLater;
logic rxSecond;
logic [7:0] sendLevels;
logic [3:0] sendCount;
logic splitLevels;

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		txOn <= 1'b0;
		rxOn <= 1'b0;
		rxAlways <= 1'b0;
		twoPins <= 1'b0;
		tailLen <= '0;
		tailLevels <= '0;
		rawEntries <= '0;
		for (int i = 0; i < 16; i++) begin
			txTable[i] <= '0;
		end
		for (int i = 0; i < 32; i++) begin
			rxTable[i] <= '0;
		end
	end else if (cfg_we) begin
		case (cfg_sel)
			2'd0: begin
				txTable[cfg_one[7:4]] <= {cfg_three[2:0], cfg_one[3:0], cfg_two};
			end
			2'd1: begin
				rxTable[{cfg_one[3:0], 1'b0}] <= cfg_two;
				rxTable[{cfg_one[3:0], 1'b1}] <= cfg_three;
			end
			2'd2: begin
				txOn <= cfg_one[7];
				rxOn <= cfg_one[6];
				rxAlways <= cfg_one[5];
				twoPins <= cfg_one[4];
				tailLen <= cfg_one[3:0];
				tailLevels <= cfg_two;
				rawEntries <= cfg_three[2:0];
			end
			default: begin
			end
		endcase
	end
end

// ---- Sending. An entry is held while its bits go to the codec, one table row (a group of levels) per bit. Raw entries, and
// entries of length 0 (repeated START, waits), go on whole. A row with no levels only changes the state. The end of the frame,
// or HALT, reaches the codec only once the held entry and the tail have gone to it.
assign txRow = txTable[{txState, holdData[0]}];
assign rowLen = txRow[11:8];
assign lastBit = holdRaw || (holdLen == 4'd1);
assign silent = holding && !holdRaw && (rowLen == 4'd0);
assign silentStall = lastBit && (groups != 2'd0) && (((groups == 2'd2) ? endsNew : endsOld) == 2'd3);
assign groupValid = holding && !silent && (groups != 2'd2);
assign tailValid = markPending && !holding && sentLevels && (tailLen != 4'd0) && (groups != 2'd2);
assign groupTaken = groupValid && tx_ready;
assign tailTaken = tailValid && !groupValid && tx_ready;
assign advance = groupTaken || (silent && !silentStall);
assign accept = txOn && send_valid && send_ready;
assign markNow = markPending && !holding && !(sentLevels && (tailLen != 4'd0));

// An entry that ends on a silent row ends with the newest group still in the codec, or at once if there is none.
assign groupDone = tx_done && (stale == 2'd0) && (groups != 2'd0);
assign endsNow = groupDone ? endsOld : 2'd0;
assign groupEnds = {1'b0, groupTaken && lastBit};

always_comb begin
	owedNext = owed + {2'd0, endsNow} - {3'd0, (owed != 4'd0)};
	if (cancel) begin
		owedNext = owedNext + {3'd0, holding};
		if (groups != 2'd0 && !groupDone) begin
			owedNext = owedNext + {2'd0, endsOld};
		end
		if (groups == 2'd2) begin
			owedNext = owedNext + {2'd0, endsNew};
		end
	end else if (silent && !silentStall && lastBit && (groups == {1'b0, groupDone})) begin
		owedNext = owedNext + 4'd1;
	end
end

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		holding <= 1'b0;
		holdRaw <= 1'b0;
		holdLen <= '0;
		holdData <= '0;
		txState <= '0;
		rawSent <= '0;
		markPending <= 1'b0;
		sentLevels <= 1'b0;
		groups <= '0;
		endsOld <= '0;
		endsNew <= '0;
		stale <= '0;
		owed <= '0;
	end else if (!txOn) begin
		holding <= 1'b0;
		txState <= '0;
		rawSent <= '0;
		markPending <= 1'b0;
		sentLevels <= 1'b0;
		groups <= '0;
		endsOld <= '0;
		endsNew <= '0;
		stale <= '0;
		owed <= '0;
	end else begin
		owed <= owedNext;
		if (stale != 2'd0 && tx_done) begin
			stale <= stale - 1'b1;
		end
		if (cancel) begin
			// The codec still reports the groups it drops: their entries are counted here instead.
			stale <= stale - {1'b0, (stale != 2'd0) && tx_done} + groups - {1'b0, groupDone};
			groups <= '0;
			endsOld <= '0;
			endsNew <= '0;
			holding <= 1'b0;
			txState <= '0;
			rawSent <= '0;
			sentLevels <= 1'b0;
		end else begin
			if (accept) begin
				holding <= 1'b1;
				holdRaw <= (send_len == 4'd0) || (rawSent != rawEntries);
				holdLen <= send_len;
				holdData <= send_data;
				if (rawSent != rawEntries && send_len != 4'd0) begin
					rawSent <= rawSent + 1'b1;
				end
			end
			if (advance) begin
				if (lastBit) begin
					holding <= 1'b0;
				end
				if (!holdRaw) begin
					holdLen <= holdLen - 1'b1;
					holdData <= holdData >> 1;
					txState <= txRow[14:12];
				end
			end
			if (groupTaken || tailTaken) begin
				sentLevels <= groupTaken;
			end
			if (markNow) begin
				txState <= '0;
				rawSent <= '0;
				sentLevels <= 1'b0;
			end
			// The two groups in the codec, oldest first
			groups <= groups - {1'b0, groupDone} + {1'b0, groupTaken || tailTaken};
			if (groupDone) begin
				endsOld <= endsNew;
				endsNew <= '0;
			end
			if (groupTaken || tailTaken) begin
				if (groups == {1'b0, groupDone}) begin
					endsOld <= groupEnds;
				end else begin
					endsNew <= groupEnds;
				end
			end else if (silent && !silentStall && lastBit) begin
				if (groups == 2'd2) begin
					if (groupDone) begin
						endsOld <= endsNew + 1'b1;
					end else begin
						endsNew <= endsNew + 1'b1;
					end
				end else if (groups == 2'd1 && !groupDone) begin
					endsOld <= endsOld + 1'b1;
				end
			end
		end
		if (mark_in || halt_in) begin
			markPending <= 1'b1;
		end else if (markNow) begin
			markPending <= 1'b0;
		end
	end
end

// On a two-pin line each level is two bits, the first for the data pin: raw entries of 2, 4, 6 or 8 bits are 1 to 4 levels.
// Entries of length 0 (waits) carry a number, not levels, and pass whole.
assign splitLevels = twoPins && !(groupValid && holdRaw && (holdLen == 4'd0));
assign sendLevels = groupValid ? (holdRaw ? holdData : txRow[7:0]) : tailLevels;
assign sendCount = groupValid ? (holdRaw ? (twoPins ? {1'b0, holdLen[3:1]} : holdLen) : rowLen) : tailLen;
assign two_pins = twoPins;
assign tx_two = {4'd0, sendLevels[7], sendLevels[5], sendLevels[3], sendLevels[1]};

always_comb begin
	if (txOn) begin
		tx_valid = groupValid || tailValid;
		tx_len = sendCount;
		tx_data = splitLevels ? {4'd0, sendLevels[6], sendLevels[4], sendLevels[2], sendLevels[0]} : sendLevels;
		send_ready = !holding && !markPending && !mark_in && !halt_in && !cancel;
		send_done = (owed != 4'd0);
		mark_out = markNow;
		halt_out = 1'b0;
	end else begin
		tx_valid = send_valid;
		tx_len = send_len;
		tx_data = send_data;
		send_ready = tx_ready;
		send_done = tx_done;
		mark_out = mark_in;
		halt_out = halt_in;
	end
end

// ---- Receiving. Before the frame's START has matched, the chain sees the levels themselves, so START can look for a raw
// pattern; the table then starts from state 0 on the next level. With rxAlways the table runs all the time and START matches
// decoded bits. The table waits in state 0 while this chain is sending. A generated clock stops with the last bit asked for,
// one clock too early for a decoded bit, so there the levels always pass unchanged.
assign rxActive = rxOn && !generating;
assign decoding = rxActive && (in_frame || rxAlways);
assign rxIndex = twoPins ? {rxState[2:0], level_view[pin_two], level_view[pin]} : {rxState, level_view[pin]};
assign rxRow = rxTable[rxIndex];

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		rxState <= '0;
		rxTick <= 1'b0;
		rxBit <= 1'b0;
		rxBad <= 1'b0;
		rxLater <= '0;
		rxSecond <= 1'b0;
	end else begin
		rxTick <= 1'b0;
		rxBad <= 1'b0;
		rxLater <= rxLater >> 1;
		if (!decoding || !line_free) begin
			rxState <= '0;
			rxLater <= '0;
		end else if (level_tick) begin
			rxState <= rxRow[3:0];
			// Output field: bit 4 clear: bit 6 = a data bit is complete, bit 5 its value. Bit 4 set: two bits, bit 5 then bit 6.
			rxTick <= rxRow[4] || rxRow[6];
			rxBad <= rxRow[7];
			if (rxRow[4] || rxRow[6]) begin
				rxBit <= rxRow[5];
			end
			rxSecond <= rxRow[6];
			rxLater <= {rxRow[4], 1'b0};
		end else if (rxLater[0]) begin
			rxTick <= 1'b1;
			rxBit <= rxSecond;
		end
	end
end

always_comb begin
	view = level_view;
	tick = level_tick;
	code_error = level_error;
	if (decoding) begin
		view[pin] = rxBit;
		tick = rxTick;
		code_error = level_error || rxBad;
	end
end

endmodule
