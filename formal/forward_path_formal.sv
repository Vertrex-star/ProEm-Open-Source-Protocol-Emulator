// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: formal/forward_path_formal.sv
// Module: forward_path_formal
// Type: Formal harness (SymbiYosys)
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Proves forward_path (v0.7.6) with every input free, in front of a real host_fifo as the destination.
//   1. fwd off: the block is plain wiring, exactly the connections before v0.7.6.
//   2. Every entry the source hands over (valid and ready) goes to exactly one place: the return path or the destination.
//   3. Only data entries (length 1 to 8) are forwarded; every other entry goes to the return path.
//   4. A forwarded write carries the source entry unchanged, and the destination FIFO accepts it (not full, not halting).
//   5. A host DATA write always reaches the destination, unchanged, whatever the forward block is doing.
// Cover: a forwarded write, a clash with a host write, a forward held by a full FIFO, a status returned while forwarding.
// =============================================================================

module forward_path_formal #(
	parameter int DEPTH = 4
) (
	input logic clk,
	input logic fwd,
	input logic src_valid,
	input logic [3:0] src_len,
	input logic [7:0] src_data,
	input logic ret_ready,
	input logic host_we,
	input logic [11:0] host_wdata,
	input logic halt,
	input logic rd_en
);

logic src_ready;
logic ret_valid;
logic [3:0] ret_len;
logic [7:0] ret_data;
logic dst_full;
logic dst_empty;
logic [11:0] dst_dout;
logic dst_we;
logic [11:0] dst_wdata;
logic fwd_write;
logic is_data;

// The destination FIFO comes out of reset at the start and stays out of it.
logic rst_n = 1'b0;
always_ff @(posedge clk) rst_n <= 1'b1;

forward_path dut (
	.fwd(fwd),
	.src_valid(src_valid),
	.src_len(src_len),
	.src_data(src_data),
	.src_ready(src_ready),
	.ret_valid(ret_valid),
	.ret_len(ret_len),
	.ret_data(ret_data),
	.ret_ready(ret_ready),
	.host_we(host_we),
	.host_wdata(host_wdata),
	.dst_full(dst_full),
	.dst_active(rst_n && !halt),
	.dst_we(dst_we),
	.dst_wdata(dst_wdata)
);

host_fifo #(
	.depth(DEPTH),
	.width(12)
) dst (
	.clk(clk),
	.rst_n(rst_n),
	.flush(halt),
	.wr_en(dst_we),
	.din(dst_wdata),
	.rd_en(rd_en),
	.full(dst_full),
	.empty(dst_empty),
	.dout(dst_dout)
);

assign is_data = (src_len != 4'd0) && (src_len <= 4'd8);
assign fwd_write = dst_we && !host_we;

always_comb begin
	// 1. fwd off: plain wiring.
	if (!fwd) begin
		assert (ret_valid == src_valid);
		assert (src_ready == ret_ready);
		assert (dst_we == host_we);
		assert (dst_wdata == host_wdata);
	end
	// The return path always sees the source entry's contents.
	assert (ret_len == src_len);
	assert (ret_data == src_data);
	// 2. A handed-over entry goes to exactly one place.
	assert ((src_valid && src_ready) == ((ret_valid && ret_ready) || fwd_write));
	assert (!(ret_valid && fwd_write));
	// 3. Only data entries are forwarded; the rest always go to the return path.
	if (src_valid && !is_data) begin
		assert (ret_valid);
		assert (!fwd_write);
	end
	if (src_valid && fwd && is_data) assert (!ret_valid);
	// 4. A forwarded write is the source entry, unchanged, and the destination accepts it.
	if (fwd_write) begin
		assert (src_valid && fwd && is_data);
		assert (dst_wdata == {src_len, src_data});
		assert (!dst_full && !halt && rst_n);
	end
	// 5. A host DATA write always reaches the destination unchanged.
	if (host_we) begin
		assert (dst_we);
		assert (dst_wdata == host_wdata);
	end
end

// Cover the cases that matter.
always_ff @(posedge clk) begin
	if (rst_n) begin
		cover (fwd_write);
		cover (fwd && src_valid && is_data && host_we && !src_ready);
		cover (fwd && src_valid && is_data && dst_full && !src_ready);
		cover (fwd && src_valid && !is_data && ret_valid && ret_ready);
		cover (fwd_write && !dst_empty);
	end
end

endmodule
