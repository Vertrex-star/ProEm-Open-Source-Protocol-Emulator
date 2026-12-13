// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: src/core/forward_path.sv
// Module: forward_path
// Type: RTL, core
// Hierarchy: tt_um_vertrex_star_proem > protocol_emulator > forward_path (x2: A to B, B to A)
// Submodules: none
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Chain-to-chain forwarding (v0.7.6). Sits between a source chain's received-entry stream and the return path,
// and in front of the other (destination) chain's host FIFO write port. With fwd low it is plain wiring: every entry goes
// to the return path and the destination FIFO sees only the host's DATA writes. With fwd high (OUT bit 0 of the source
// chain), received data entries (length 1 to 8) are written into the destination's host FIFO instead, so a write frame
// there sends them on without the host; statuses, CRC results and length-0 entries (NACK) still go to the host. A host
// DATA write to the destination wins a clash; while the destination FIFO is full, or its chain is in reset or halting (HALT
// flushes that FIFO), the entry waits in the source chain's own buffer, which reports an overflow if that fills in turn.
// =============================================================================

module forward_path (
	input logic fwd,
	// The source chain's received entries
	input logic src_valid,
	input logic [3:0] src_len,
	input logic [7:0] src_data,
	output logic src_ready,
	// To the return path
	output logic ret_valid,
	output logic [3:0] ret_len,
	output logic [7:0] ret_data,
	input logic ret_ready,
	// The host's DATA writes for the destination chain, from the control unit
	input logic host_we,
	input logic [11:0] host_wdata,
	// The destination chain's host FIFO
	input logic dst_full,
	input logic dst_active,
	output logic dst_we,
	output logic [11:0] dst_wdata
);

logic is_data;
logic forwarding;
logic fwd_write;

assign is_data = (src_len != 4'd0) && (src_len <= 4'd8);
assign forwarding = fwd && is_data;
assign fwd_write = forwarding && src_valid && !host_we && !dst_full && dst_active;

assign ret_valid = src_valid && !forwarding;
assign ret_len = src_len;
assign ret_data = src_data;
assign src_ready = forwarding ? fwd_write : ret_ready;

assign dst_we = host_we || fwd_write;
assign dst_wdata = fwd_write ? {src_len, src_data} : host_wdata;

endmodule
