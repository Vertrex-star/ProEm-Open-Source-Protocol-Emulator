// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/qspi_target_formal.sv
// Module: qspi_target_formal
// Type: Formal harness (SymbiYosys)
// Hierarchy: qspi_target_formal
// Submodules: qspi_target
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves the quad-SPI link against a reference host that clocks SPI mode 0 at the pins: every whole byte the host
// sends reaches the control unit once, in order, within 4 clocks; every byte taken from the return path reaches the host once,
// in order, including after a transaction cut short; 0x00 fills only when nothing was waiting; the output is steady when the
// host samples it. The free task drops the host's timing rules and proves what must hold whatever the pins do.
// =============================================================================

module qspi_target_formal (
	input logic clk,
	input logic rst_n,
	input logic sck,
	input logic cs_n,
	input logic [3:0] din,
	input logic tx_avail,
	input logic [7:0] tx_byte
);

// The host's timing, in system clocks: each SCK level lasts at least HALF clocks (HALF = 3 is SCK at clk/6), CS_n stays put for
// at least CS_GAP clocks (so the first rising edge comes at least 100 ns after CS_n falls), and the pins change only on clock
// edges.
localparam int HALF = 3;
localparam int CS_GAP = 5;

(* anyconst *) logic enable;

logic tx_take;
logic [3:0] dout;
logic [7:0] rx_data;
logic rx_valid;

qspi_target dut (
	.clk(clk),
	.rst_n(rst_n),
	.enable(enable),
	.sck(sck),
	.cs_n(cs_n),
	.din(din),
	.tx_avail(tx_avail),
	.tx_byte(tx_byte),
	.tx_take(tx_take),
	.dout(dout),
	.rx_data(rx_data),
	.rx_valid(rx_valid)
);

logic started;
logic sckLast;
logic csLast;
logic [3:0] dinLast;
logic [3:0] doutLast;
logic [3:0] sckAge;
logic [3:0] csAge;
logic [3:0] outAge;
logic held;
logic [7:0] heldByte;
logic pinRise;
logic pinCsRise;
logic pinCsFall;
logic rxValidLast;
logic abortSeen;

initial assume (!rst_n);
initial begin
	started = 1'b0;
	sckLast = 1'b0;
	csLast = 1'b1;
	dinLast = '0;
	doutLast = '0;
	sckAge = '0;
	csAge = '0;
	outAge = 4'd15;
	held = 1'b0;
	heldByte = '0;
	rxValidLast = 1'b0;
	abortSeen = 1'b0;
end

assign pinRise = started && sck && !sckLast && !cs_n;
assign pinCsRise = started && cs_n && !csLast;
assign pinCsFall = started && !cs_n && csLast;

always_ff @(posedge clk) begin
	begin
		started <= 1'b1;
		rxValidLast <= rx_valid;
		sckLast <= sck;
		csLast <= cs_n;
		dinLast <= din;
		doutLast <= dout;
		sckAge <= (sck != sckLast) ? 4'd0 : ((sckAge == 4'd15) ? sckAge : sckAge + 4'd1);
		csAge <= (cs_n != csLast) ? 4'd0 : ((csAge == 4'd15) ? csAge : csAge + 4'd1);
		// Clocks since an SCK rising edge or a CS_n edge at the pins: the only events that move OUT[3:0].
		outAge <= (pinRise || pinCsFall || pinCsRise) ? 4'd0 : ((outAge == 4'd15) ? outAge : outAge + 4'd1);
		// The return path holds a byte steady until it is taken (return_path_formal proves it does).
		held <= tx_avail && !tx_take;
		heldByte <= tx_byte;
	end
end

always_comb begin
	if (started) begin
		assume (rst_n);
	end
	if (held) begin
		assume (tx_avail && tx_byte == heldByte);
	end
`ifndef FREE
	assume (enable);
	// The host is idle (CS_n high, SCK low) while the chip comes out of reset.
	if (!started) begin
		assume (cs_n && !sck);
	end
	if (started) begin
		// SPI mode 0: SCK idles low, and is low whenever CS_n is high.
		if (cs_n) begin
			assume (!sck);
		end
		// Each SCK level lasts at least HALF clocks.
		if (sck != sckLast) begin
			assume (sckAge >= HALF - 1);
		end
		// CS_n changes only with SCK low, at least HALF clocks after the last SCK edge, and stays put for CS_GAP clocks.
		if (cs_n != csLast) begin
			assume (!sck && !sckLast && sckAge >= HALF - 1 && csAge >= CS_GAP - 1);
		end
		// The first rising edge comes at least CS_GAP clocks after CS_n falls.
		if (sck && !sckLast) begin
			assume (csAge >= CS_GAP - 1);
		end
		// The host changes its lanes on the falling edge of SCK, or while CS_n is high.
		if (din != dinLast) begin
			assume ((cs_n && csLast) || (!sck && sckLast));
		end
	end
	// Data from the return path is never 0x00 here, so the host can tell it from the 0x00 fill. The target never looks at
	// the value of a byte, so a 0x00 byte moves exactly like any other.
	assume (tx_byte != 8'h00);
`endif
end

// ---- Reference host, receiving side: what the host sent, byte by byte, at the pins
logic refPhase;
logic [3:0] refHigh;
logic [7:0] refByte;
logic refPending;
logic [2:0] pendAge;

// ---- Reference host, sending side: bytes taken from the return path and not yet seen whole by the host
logic hostPhase;
logic [3:0] hostHigh;
logic hostComplete;
logic [7:0] hostByteNow;
logic [1:0] queued;
logic [7:0] q0;
logic [7:0] q1;
logic startPending;

// The host has a byte whole at the rising edge that clocks its low nibble.
assign hostComplete = pinRise && hostPhase;
assign hostByteNow = {hostHigh, dout};

initial begin
	refPhase = 1'b0;
	refHigh = '0;
	refByte = '0;
	refPending = 1'b0;
	pendAge = '0;
	hostPhase = 1'b0;
	hostHigh = '0;
	queued = '0;
	q0 = '0;
	q1 = '0;
	startPending = 1'b0;
end

always_ff @(posedge clk) begin
	if (rst_n) begin
		pendAge <= refPending ? ((pendAge == 3'd7) ? pendAge : pendAge + 3'd1) : 3'd0;
		if (pinCsRise) begin
			refPhase <= 1'b0;
			hostPhase <= 1'b0;
			if (hostPhase) begin
				abortSeen <= 1'b1;
			end
		end else if (pinRise) begin
			if (refPhase) begin
				refByte <= {refHigh, din};
				refPending <= 1'b1;
				refPhase <= 1'b0;
			end else begin
				refHigh <= din;
				refPhase <= 1'b1;
			end
			if (hostPhase) begin
				hostPhase <= 1'b0;
			end else begin
				hostHigh <= dout;
				hostPhase <= 1'b1;
			end
		end
		if (rx_valid) begin
			refPending <= 1'b0;
		end
		// Queue of taken bytes: push on take, pop when the host has the byte whole (and it is not the 0x00 fill).
		begin
			logic pop;
			logic [1:0] n;
			pop = hostComplete && hostByteNow != 8'h00;
			n = queued;
			if (pop) begin
				q0 <= q1;
				n = n - 2'd1;
			end
			if (tx_take) begin
				if (n == 2'd0) begin
					q0 <= tx_byte;
				end else begin
					q1 <= tx_byte;
				end
				n = n + 2'd1;
			end
			queued <= n;
			// Was anything waiting when the host started a byte? (CS_n falling, or the last edge of the byte before.)
			if (pinCsFall || hostComplete) begin
				startPending <= (n != 2'd0);
			end
		end
	end
end

always_comb begin
	if (rst_n && started) begin
		// Whatever the pins do: a byte reaches the control unit at most every other clock (it drops one arriving on its EXECUTE
		// clock), a byte is taken only when one is offered, and nothing moves with the link off.
		assert (!(rx_valid && rxValidLast));
		assert (!tx_take || tx_avail);
		if (!enable) begin
			assert (!tx_take && !rx_valid);
		end
`ifndef FREE
		assert (queued <= 2'd2);
		// Bytes in: each whole byte reaches the control unit, once, in order, within 4 clocks of its last edge.
		if (rx_valid) begin
			assert (refPending && rx_data == refByte);
		end
		if (pinRise && refPhase) begin
			assert (!refPending);
		end
		assert (pendAge <= 3'd4);
		// Bytes out: steady on the lanes when the host samples them, and in fact from 3 clocks after an SCK rising edge or a
		// CS_n edge until the next one (the timing table in the ISA).
		if (pinRise) begin
			assert (dout == doutLast);
		end
		if (outAge >= 4'd3) begin
			assert (dout == doutLast);
		end
		// A byte on offer is taken at once when the target holds none, so the return path never waits on an empty link.
		if (tx_avail && queued == 2'd0) begin
			assert (tx_take);
		end
		// Every byte the host gets is the next taken byte, or the 0x00 fill, and the fill only when nothing was waiting.
		if (hostComplete) begin
			if (hostByteNow != 8'h00) begin
				assert (queued != 2'd0 && hostByteNow == q0);
			end else begin
				assert (!startPending);
			end
		end
`endif
	end
end

always_comb begin
	if (rst_n && started) begin
		cover (rx_valid && rx_data == 8'hA5);
		cover (hostComplete && hostByteNow == 8'h3C && queued == 2'd2);
		cover (hostComplete && hostByteNow == 8'h00);
		// A byte cut short by CS_n, then sent whole in the next transaction.
		cover (hostComplete && hostByteNow == 8'h96 && abortSeen);
	end
end

endmodule
