// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/frame_buffer_formal.sv
// Module: frame_buffer_formal
// Type: Formal harness (SymbiYosys)
// Hierarchy: frame_buffer_formal
// Submodules: frame_buffer
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves the frame buffer as the host FIFO, plus commit and rollback: rollback drops exactly the uncommitted
// entries and reads only ever see committed ones. A tracked entry shows values come out unchanged and in order.
// =============================================================================

module frame_buffer_formal #(
	parameter int DEPTH = 4
) (
	input logic clk,
	input logic rst_n,
	input logic wr_en,
	input logic [3:0] din,
	input logic commit,
	input logic commit_all,
	input logic rollback,
	input logic rd_en,
	input logic pick
);

// Counter width for any DEPTH (the .sby file proves depth 4 and the depth the chip uses).
localparam int CW = $clog2(DEPTH) + 2;

logic full;
logic almost_full;
logic empty;
logic [3:0] dout;

frame_buffer #(
	.depth(DEPTH),
	.width(4)
) dut (
	.clk(clk),
	.rst_n(rst_n),
	.wr_en(wr_en),
	.din(din),
	.commit(commit),
	.commit_all(commit_all),
	.rollback(rollback),
	.rd_en(rd_en),
	.full(full),
	.almost_full(almost_full),
	.empty(empty),
	.dout(dout)
);

logic started;
logic [CW-1:0] total;
logic [CW-1:0] committed;
logic [CW-1:0] totalNext;
logic tracking;
logic [3:0] trackedValue;
logic [CW-1:0] trackedPos;
logic checkRead;
logic wrFire;
logic rdFire;
// Pointers and occupancy of the buffer (set by connect -set in the prove_chip task only).
localparam int PW = $clog2(DEPTH) + 1;
logic [PW-1:0] peek_wr;
logic [PW-1:0] peek_cm;
logic [PW-1:0] peek_rd;
logic [PW-1:0] peek_used;

assign wrFire = wr_en && !full && !rollback;
assign rdFire = rd_en && !empty;
assign totalNext = (rollback ? committed : total + wrFire) - rdFire;

initial assume (!rst_n);
initial started = 1'b0;

always_ff @(posedge clk) begin
	started <= 1'b1;
end

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		total <= '0;
		committed <= '0;
		tracking <= 1'b0;
		trackedValue <= '0;
		trackedPos <= '0;
		checkRead <= 1'b0;
	end else begin
		total <= totalNext;
		if (rollback) begin
			committed <= committed - rdFire;
		end else if (commit_all) begin
			committed <= total + wrFire - rdFire;
		end else if (commit) begin
			committed <= total - rdFire;
		end else begin
			committed <= committed - rdFire;
		end
		checkRead <= tracking && rdFire && (trackedPos == 0);
		if (tracking) begin
			if (rdFire && trackedPos == 0) begin
				tracking <= 1'b0;
			end else if (rollback && trackedPos >= committed) begin
				tracking <= 1'b0;
			end else if (rdFire) begin
				trackedPos <= trackedPos - 1'b1;
			end
		end else if (wrFire && pick) begin
			tracking <= 1'b1;
			trackedValue <= din;
			trackedPos <= total - rdFire;
		end
	end
end

always_comb begin
	if (started && rst_n) begin
		assert (committed <= total);
		assert (total <= DEPTH);
		assert (full == (total == DEPTH));
		assert (almost_full == (total >= DEPTH - 1));
		assert (empty == (committed == 0));
`ifdef CHIP_DEPTH
		// prove_chip (k-induction at the chip's depth): occupancy, commit point and flags, tied to the pointers.
		// Data order and rollback of the data are proved by the depth-4 PDR task; the code is the same for every depth.
		assert (total == CW'(PW'(peek_wr - peek_rd)));
		assert (committed == CW'(PW'(peek_cm - peek_rd)));
		assert (CW'(peek_used) == total);
`else
		if (tracking) begin
			assert (trackedPos < total);
		end
		if (checkRead) begin
			assert (dout == trackedValue);
		end
`endif
	end
end

always_comb begin
	if (started && rst_n) begin
		cover (full && empty);
		cover (checkRead);
	end
end

endmodule
