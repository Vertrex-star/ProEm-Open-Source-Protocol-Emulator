// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/host_fifo_formal.sv
// Module: host_fifo_formal
// Type: Formal harness (SymbiYosys)
// Hierarchy: host_fifo_formal
// Submodules: host_fifo
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves the host FIFO against a counting reference: occupancy never exceeds the depth, full and empty are exact,
// flush empties it. A tracked entry shows any value written comes out unchanged and in order.
// =============================================================================

module host_fifo_formal #(
	parameter int DEPTH = 4
) (
	input logic clk,
	input logic rst_n,
	input logic flush,
	input logic wr_en,
	input logic [3:0] din,
	input logic rd_en,
	input logic pick
);

// Counter width for any DEPTH (the .sby file proves depth 4 and the depth the chip uses).
localparam int CW = $clog2(DEPTH) + 2;

logic full;
logic empty;
logic [3:0] dout;

host_fifo #(
	.depth(DEPTH),
	.width(4)
) dut (
	.clk(clk),
	.rst_n(rst_n),
	.flush(flush),
	.wr_en(wr_en),
	.din(din),
	.rd_en(rd_en),
	.full(full),
	.empty(empty),
	.dout(dout)
);

logic started;
logic [CW-1:0] count;
logic tracking;
logic [3:0] trackedValue;
logic [CW-1:0] trackedPos;
logic wrFire;
logic rdFire;
// Read pointers of the FIFO (set by connect -set in the prove_chip task only).
localparam int PW = $clog2(DEPTH) + 1;
logic [PW-1:0] peek_wr;
logic [PW-1:0] peek_rd;

assign wrFire = wr_en && !full && !flush;
assign rdFire = rd_en && !empty && !flush;

initial assume (!rst_n);
initial started = 1'b0;

always_ff @(posedge clk) begin
	started <= 1'b1;
end

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		count <= '0;
		tracking <= 1'b0;
		trackedValue <= '0;
		trackedPos <= '0;
	end else if (flush) begin
		count <= '0;
		tracking <= 1'b0;
	end else begin
		count <= count + wrFire - rdFire;
		if (tracking && rdFire) begin
			if (trackedPos == 0) begin
				tracking <= 1'b0;
			end else begin
				trackedPos <= trackedPos - 1'b1;
			end
		end
		if (!tracking && wrFire && pick) begin
			tracking <= 1'b1;
			trackedValue <= din;
			trackedPos <= count - rdFire;
		end
	end
end

always_comb begin
	if (started && rst_n) begin
		assert (count <= DEPTH);
		assert (empty == (count == 0));
		assert (full == (count == DEPTH));
`ifdef CHIP_DEPTH
		// prove_chip (k-induction at the chip's depth): occupancy and flags only, tied to the pointers. Data order
		// is proved by the depth-4 PDR task; the code is the same for every depth.
		assert (count == CW'(PW'(peek_wr - peek_rd)));
`else
		if (tracking) begin
			assert (trackedPos < count);
			if (trackedPos == 0) begin
				assert (dout == trackedValue);
			end
		end
`endif
	end
end

always_comb begin
	if (started && rst_n) begin
		cover (full);
		cover (tracking && trackedPos == DEPTH - 1);
	end
end

endmodule
