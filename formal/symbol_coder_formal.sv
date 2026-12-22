// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/symbol_coder_formal.sv
// Module: symbol_coder_formal
// Type: Formal harness (SymbiYosys)
// Hierarchy: symbol_coder_formal
// Submodules: symbol_coder
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves the symbol coder for every table. Off: every output equals its input. Sending: a second copy of the tables,
// written from the ISA, is walked one data bit at a time; every group of levels handed to the codec is the one the table gives,
// in order, raw entries go unchanged, the tail comes once after the last entry, and the end of frame only after the tail. Each
// entry taken is reported finished exactly once, however its groups end or are cancelled, and never while one of its groups is
// still in the codec. Receiving: ticks, bits, errors and the state follow the table one clock after each level.
// The codec is modelled by its contract: up to two groups, each reported once, in order; a cancel reports those it drops within
// two clocks and takes no new group's report in between.
// =============================================================================

module symbol_coder_formal (
	input logic clk,
	input logic rst_n,
	input logic cfg_we,
	input logic [1:0] cfg_sel,
	input logic [7:0] cfg_one,
	input logic [7:0] cfg_two,
	input logic [7:0] cfg_three,
	input logic generating,
	input logic in_frame,
	input logic line_free,
	input logic cancel,
	input logic mark_in,
	input logic halt_in,
	input logic send_valid,
	input logic [3:0] send_len,
	input logic [7:0] send_data,
	input logic codec_free,
	input logic codec_ends,
	input logic [2:0] pin,
	input logic [2:0] pin_two,
	input logic [7:0] level_view,
	input logic level_tick,
	input logic level_error
);

logic send_ready;
logic send_done;
logic mark_out;
logic halt_out;
logic tx_valid;
logic [3:0] tx_len;
logic [7:0] tx_data;
logic two_pins;
logic [7:0] tx_two;
logic tx_ready;
logic tx_done;
logic [7:0] view;
logic tick;
logic code_error;

symbol_coder dut (.*);

initial assume (!rst_n);
logic started;
initial started = 1'b0;
always_ff @(posedge clk) begin
	started <= 1'b1;
	if (started) begin
		assume (rst_n);
	end
end

// ---- The mode and tables, kept a second time as the ISA describes them
logic txOn;
logic rxOn;
logic rxAlways;
logic twoPins;
logic [3:0] tailLen;
logic [7:0] tailLevels;
logic [2:0] rawEntries;
logic [14:0] txRows [0:15];
logic [7:0] rxRows [0:31];

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		{txOn, rxOn, rxAlways, twoPins, tailLen, tailLevels, rawEntries} <= '0;
		for (int i = 0; i < 16; i++) begin
			txRows[i] <= '0;
		end
		for (int i = 0; i < 32; i++) begin
			rxRows[i] <= '0;
		end
	end else if (cfg_we) begin
		case (cfg_sel)
			2'd0: txRows[cfg_one[7:4]] <= {cfg_three[2:0], cfg_one[3:0], cfg_two};
			2'd1: begin
				rxRows[{cfg_one[3:0], 1'b0}] <= cfg_two;
				rxRows[{cfg_one[3:0], 1'b1}] <= cfg_three;
			end
			2'd2: {txOn, rxOn, rxAlways, twoPins, tailLen, tailLevels, rawEntries} <= {cfg_one[7:4], cfg_one[3:0], cfg_two, cfg_three[2:0]};
			default: ;
		endcase
	end
end

// ---- The codec's contract
logic [1:0] inCodec;
logic [1:0] dropping;
logic groupOut;
logic groupEnd;
assign tx_ready = codec_free && (inCodec < 2'd2) && !cancel;
assign groupOut = tx_valid && tx_ready;
assign tx_done = (dropping != 2'd0) || (codec_ends && inCodec != 2'd0);
assign groupEnd = (dropping == 2'd0) && codec_ends && (inCodec != 2'd0);

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		inCodec <= '0;
		dropping <= '0;
	end else if (cancel) begin
		dropping <= dropping - {1'b0, dropping != 2'd0} + inCodec - {1'b0, groupEnd};
		inCodec <= '0;
	end else begin
		dropping <= dropping - {1'b0, dropping != 2'd0};
		inCodec <= inCodec + {1'b0, groupOut} - {1'b0, groupEnd};
	end
end

// ---- Sending, from the ISA: the entry in hand, the table state, and what is still to come before the end of frame
logic have;
logic raw;
logic [3:0] left;
logic [7:0] bitsLeft;
logic [2:0] refState;
logic [2:0] rawLeft;       // counted down here, from the setting as it stands when the frame's first entry comes
logic fresh;               // no entry of this frame yet
logic levelsSent;
logic marked;
logic [4:0] open;       // entries taken and not yet reported
logic lastOld;          // the older (newer) group in the codec is the last of its entry
logic lastNew;
logic [14:0] row;
logic [7:0] levels;
logic take;
logic [2:0] rawNow;
logic isLast;
logic silent;
logic needTail;
logic peek_advance;     // when the block steps over a row without levels, which cannot be seen outside
logic busy;
logic [3:0] quiet;

assign rawNow = fresh ? rawEntries : rawLeft;
assign take = txOn && send_valid && send_ready;
assign row = txRows[{refState, bitsLeft[0]}];
assign levels = have ? (raw ? bitsLeft : row[7:0]) : tailLevels;
assign isLast = raw || (left == 4'd1);
assign silent = have && !raw && (row[11:8] == 4'd0);
assign needTail = levelsSent && (tailLen != 4'd0);
assign busy = !fresh || levelsSent || (open != 5'd0) || have || marked || (inCodec != 2'd0) || (dropping != 2'd0) || send_valid || cancel || mark_in || halt_in;

always_comb begin
	// The control unit refuses lengths above 8, and a program changes the tables and the mode only between frames.
	assume (!(cfg_we && cfg_sel != 2'd1 && cfg_one[3:0] > 4'd8));
	assume (!(cfg_we && busy));
	assume (send_len <= 4'd8);
end

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		have <= 1'b0;
		raw <= 1'b0;
		left <= '0;
		bitsLeft <= '0;
		refState <= '0;
		rawLeft <= '0;
		fresh <= 1'b1;
		levelsSent <= 1'b0;
		marked <= 1'b0;
		open <= '0;
		lastOld <= 1'b0;
		lastNew <= 1'b0;
		quiet <= '0;
	end else if (!txOn) begin
		fresh <= 1'b1;
		refState <= '0;
		levelsSent <= 1'b0;
		quiet <= '0;
	end else begin
		open <= open + {4'd0, take} - {4'd0, send_done};
		marked <= (marked && !mark_out) || mark_in || halt_in;
		quiet <= (have || take || groupOut || inCodec != 2'd0 || dropping != 2'd0 || cancel) ? 4'd0 : ((quiet == 4'd15) ? quiet : quiet + 1'b1);
		if (cancel) begin
			have <= 1'b0;
			refState <= '0;
			fresh <= 1'b1;
			levelsSent <= 1'b0;
			lastOld <= 1'b0;
			lastNew <= 1'b0;
		end else begin
			if (take) begin
				have <= 1'b1;
				raw <= (send_len == 4'd0) || (rawNow != 3'd0);
				left <= send_len;
				bitsLeft <= send_data;
				rawLeft <= rawNow - {2'd0, (rawNow != 3'd0) && (send_len != 4'd0)};
				fresh <= 1'b0;
			end
			if (have && (silent ? peek_advance : groupOut)) begin
				have <= !isLast;
				if (!raw) begin
					left <= left - 1'b1;
					bitsLeft <= bitsLeft >> 1;
					refState <= row[14:12];
				end
			end
			if (groupOut) begin
				levelsSent <= have;
			end
			if (mark_out) begin
				refState <= '0;
				fresh <= 1'b1;
				levelsSent <= 1'b0;
			end
			if (groupEnd) begin
				lastOld <= lastNew;
				lastNew <= 1'b0;
			end
			if (groupOut) begin
				if (inCodec == {1'b0, groupEnd}) begin
					lastOld <= have && isLast;
				end else begin
					lastNew <= have && isLast;
				end
			end
		end
	end
end

// ---- Receiving, from the ISA
logic decoding;
logic [3:0] rxState;
logic [7:0] rxRow;
logic refTick;
logic refBit;
logic refBad;
logic levelIn;
logic oneBit;
logic twoBits;
logic secondDue;           // the second bit of a pair comes two clocks after the first
logic secondNext;
logic secondBit;
logic [7:0] refView;

assign decoding = rxOn && !generating && (in_frame || rxAlways);
assign rxRow = twoPins ? rxRows[{rxState[2:0], level_view[pin_two], level_view[pin]}] : rxRows[{rxState, level_view[pin]}];
// The output field, bits 6 to 4: 0 or 2 nothing, 4 and 6 the bit 0 or 1, and with bit 4 set two bits, bit 5 then bit 6
assign levelIn = decoding && line_free && level_tick;
assign oneBit = (rxRow[6:4] == 3'd4) || (rxRow[6:4] == 3'd6);
assign twoBits = rxRow[4];

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		rxState <= '0;
		refTick <= 1'b0;
		refBit <= 1'b0;
		refBad <= 1'b0;
		secondDue <= 1'b0;
		secondNext <= 1'b0;
		secondBit <= 1'b0;
	end else begin
		refTick <= levelIn ? (oneBit || twoBits) : (decoding && line_free && secondNext);
		refBad <= levelIn && rxRow[7];
		if (levelIn && (oneBit || twoBits)) begin
			refBit <= rxRow[5];
		end else if (!levelIn && decoding && line_free && secondNext) begin
			refBit <= secondBit;
		end
		secondDue <= levelIn && twoBits;
		secondNext <= !levelIn && decoding && line_free && secondDue;
		if (levelIn) begin
			secondBit <= rxRow[6];
		end
		rxState <= !(decoding && line_free) ? 4'd0 : (level_tick ? rxRow[3:0] : rxState);
	end
end

always_comb begin
	refView = level_view;
	refView[pin] = refBit;
end

`ifndef MUTATION
logic peek_holding;
logic peek_holdRaw;
logic [3:0] peek_holdLen;
logic [7:0] peek_holdData;
logic [2:0] peek_txState;
logic [2:0] peek_rawSent;
logic peek_markPending;
logic peek_sentLevels;
logic [1:0] peek_groups;
logic [1:0] peek_endsOld;
logic [1:0] peek_endsNew;
logic [1:0] peek_stale;
logic [3:0] peek_owed;
logic [3:0] peek_rxState;
logic peek_rxTick;
logic peek_rxBit;
logic peek_rxBad;
logic [1:0] peek_rxLater;
logic peek_rxSecond;
logic peek_twoPins;
logic peek_txOn;
logic peek_rxOn;
logic peek_rxAlways;
logic [3:0] peek_tailLen;
logic [7:0] peek_tailLevels;
logic [2:0] peek_rawEntries;
logic [14:0] peek_tx0;
logic [14:0] peek_tx1;
logic [14:0] peek_tx2;
logic [14:0] peek_tx3;
logic [14:0] peek_tx4;
logic [14:0] peek_tx5;
logic [14:0] peek_tx6;
logic [14:0] peek_tx7;
logic [14:0] peek_tx8;
logic [14:0] peek_tx9;
logic [14:0] peek_tx10;
logic [14:0] peek_tx11;
logic [14:0] peek_tx12;
logic [14:0] peek_tx13;
logic [14:0] peek_tx14;
logic [14:0] peek_tx15;
logic [7:0] peek_rx0;
logic [7:0] peek_rx1;
logic [7:0] peek_rx2;
logic [7:0] peek_rx3;
logic [7:0] peek_rx4;
logic [7:0] peek_rx5;
logic [7:0] peek_rx6;
logic [7:0] peek_rx7;
logic [7:0] peek_rx8;
logic [7:0] peek_rx9;
logic [7:0] peek_rx10;
logic [7:0] peek_rx11;
logic [7:0] peek_rx12;
logic [7:0] peek_rx13;
logic [7:0] peek_rx14;
logic [7:0] peek_rx15;
logic [7:0] peek_rx16;
logic [7:0] peek_rx17;
logic [7:0] peek_rx18;
logic [7:0] peek_rx19;
logic [7:0] peek_rx20;
logic [7:0] peek_rx21;
logic [7:0] peek_rx22;
logic [7:0] peek_rx23;
logic [7:0] peek_rx24;
logic [7:0] peek_rx25;
logic [7:0] peek_rx26;
logic [7:0] peek_rx27;
logic [7:0] peek_rx28;
logic [7:0] peek_rx29;
logic [7:0] peek_rx30;
logic [7:0] peek_rx31;
`endif

always_comb begin
	if (started && rst_n) begin
		assert (two_pins == twoPins);
		if (!txOn) begin
			// Off: wiring
			assert (tx_valid == send_valid && tx_len == send_len && tx_data == send_data && send_ready == tx_ready);
			assert (send_done == tx_done && mark_out == mark_in && halt_out == halt_in);
		end else begin
			// Every group handed over is the next one the table gives, or the tail.
			if (tx_valid) begin
				assert (have ? !silent : (marked && needTail));
				assert (tx_len == (have ? (raw ? (twoPins ? left / 2 : left) : row[11:8]) : tailLen));
				// One pin: the levels as they are. Two pins: each level is two bits, the first on the data pin.
				if (!twoPins || (have && raw && left == 4'd0)) begin
					assert (tx_data == levels);
				end else begin
					for (int i = 0; i < 4; i++) begin
						assert ({tx_two[i], tx_data[i]} == levels[2 * i +: 2]);
					end
				end
			end
			// Nothing is held back while the codec has room.
			assert (!(have && !silent && inCodec == 2'd0 && dropping == 2'd0) || tx_valid);
			assert (!(marked && !have && needTail && inCodec == 2'd0 && dropping == 2'd0) || tx_valid);
			assert (!(silent && inCodec == 2'd0 && !cancel) || peek_advance);
			// The end of frame passes once, after the last entry and the tail.
			assert (mark_out == (marked && !have && !needTail));
			assert (!halt_out);
			assert (!(send_ready && (have || marked)));
			// Each entry is reported once, and not while its last group is still to come or in the codec.
			assert (!(send_done && open == 5'd0));
			assert (open >= {4'd0, have} + {4'd0, lastOld} + {4'd0, lastNew});
			// With nothing in hand and nothing in the codec, one is reported every clock until none is open.
			assert (quiet == 4'd0 || open == 5'd0 || send_done);
			assert (!(quiet == 4'd8) || open == 5'd0);
		end
		if (decoding) begin
			assert (tick == refTick && view == refView && code_error == (level_error || refBad));
		end else begin
			assert (tick == level_tick && view == level_view && code_error == level_error);
		end

`ifndef MUTATION
		// Helper invariants for k-induction
		assert ({peek_txOn, peek_rxOn, peek_rxAlways, peek_twoPins, peek_tailLen, peek_tailLevels, peek_rawEntries} == {txOn, rxOn, rxAlways, twoPins, tailLen, tailLevels, rawEntries});
		assert (peek_rxState == rxState && peek_rxTick == refTick && peek_rxBit == refBit && peek_rxBad == refBad);
		assert (peek_rxLater == {secondDue, secondNext} && peek_rxSecond == secondBit);
		assert (peek_tx0 == txRows[0]);
		assert (peek_tx1 == txRows[1]);
		assert (peek_tx2 == txRows[2]);
		assert (peek_tx3 == txRows[3]);
		assert (peek_tx4 == txRows[4]);
		assert (peek_tx5 == txRows[5]);
		assert (peek_tx6 == txRows[6]);
		assert (peek_tx7 == txRows[7]);
		assert (peek_tx8 == txRows[8]);
		assert (peek_tx9 == txRows[9]);
		assert (peek_tx10 == txRows[10]);
		assert (peek_tx11 == txRows[11]);
		assert (peek_tx12 == txRows[12]);
		assert (peek_tx13 == txRows[13]);
		assert (peek_tx14 == txRows[14]);
		assert (peek_tx15 == txRows[15]);
		assert (peek_rx0 == rxRows[0]);
		assert (peek_rx1 == rxRows[1]);
		assert (peek_rx2 == rxRows[2]);
		assert (peek_rx3 == rxRows[3]);
		assert (peek_rx4 == rxRows[4]);
		assert (peek_rx5 == rxRows[5]);
		assert (peek_rx6 == rxRows[6]);
		assert (peek_rx7 == rxRows[7]);
		assert (peek_rx8 == rxRows[8]);
		assert (peek_rx9 == rxRows[9]);
		assert (peek_rx10 == rxRows[10]);
		assert (peek_rx11 == rxRows[11]);
		assert (peek_rx12 == rxRows[12]);
		assert (peek_rx13 == rxRows[13]);
		assert (peek_rx14 == rxRows[14]);
		assert (peek_rx15 == rxRows[15]);
		assert (peek_rx16 == rxRows[16]);
		assert (peek_rx17 == rxRows[17]);
		assert (peek_rx18 == rxRows[18]);
		assert (peek_rx19 == rxRows[19]);
		assert (peek_rx20 == rxRows[20]);
		assert (peek_rx21 == rxRows[21]);
		assert (peek_rx22 == rxRows[22]);
		assert (peek_rx23 == rxRows[23]);
		assert (peek_rx24 == rxRows[24]);
		assert (peek_rx25 == rxRows[25]);
		assert (peek_rx26 == rxRows[26]);
		assert (peek_rx27 == rxRows[27]);
		assert (peek_rx28 == rxRows[28]);
		assert (peek_rx29 == rxRows[29]);
		assert (peek_rx30 == rxRows[30]);
		assert (peek_rx31 == rxRows[31]);
		assert (peek_sentLevels == levelsSent && peek_txState == refState && rawNow == rawEntries - peek_rawSent && peek_rawSent <= rawEntries && (!fresh || peek_rawSent == 3'd0));
		if (txOn) begin
			assert (peek_holding == have && peek_markPending == marked);
			assert (!have || (peek_holdRaw == raw && peek_holdLen == left && peek_holdData == bitsLeft));
			assert (!have || raw || (left >= 4'd1 && left <= 4'd8));
			assert (peek_groups == inCodec && peek_stale == dropping && inCodec <= 2'd2 && dropping <= 2'd2);
			assert (open == {4'd0, have} + {1'b0, peek_owed} + {3'd0, peek_endsOld} + {3'd0, peek_endsNew});
			assert (peek_endsOld >= {1'b0, lastOld} && peek_endsNew >= {1'b0, lastNew});
			assert (inCodec != 2'd0 || (peek_endsOld == 2'd0 && !lastOld));
			assert (inCodec == 2'd2 || (peek_endsNew == 2'd0 && !lastNew));
			assert (open <= 5'd7 && (quiet == 4'd0 || open == 5'd0 || open + {1'b0, quiet} <= 5'd8));
			assert (quiet == 4'd0 || (inCodec == 2'd0 && !have));
		end else begin
			assert (!have && !marked && open == 5'd0 && !lastOld && !lastNew);
			assert (!peek_holding && !peek_markPending && peek_owed == 4'd0 && peek_groups == 2'd0 && peek_stale == 2'd0 && peek_endsOld == 2'd0 && peek_endsNew == 2'd0);
		end
`endif
	end
end

always_comb begin
	if (started && rst_n) begin
		cover (txOn && mark_out && levelsSent == 1'b0 && tailLen == 4'd3 && open == 5'd0);
		cover (txOn && tx_valid && have && !raw && left == 4'd2 && row[11:8] == 4'd5 && refState == 3'd3);
		cover (txOn && silent && isLast && inCodec == 2'd2);
		cover (txOn && cancel && have && inCodec == 2'd2);
		cover (txOn && rawEntries == 3'd2 && have && !raw);
		cover (decoding && refTick && refBit && rxState == 4'd9);
		cover (decoding && refBad);
		cover (twoPins && decoding && secondNext && secondBit);
		cover (txOn && twoPins && tx_valid && have && !raw && tx_len == 4'd3 && tx_two[2] && !tx_data[2]);
	end
end

endmodule
