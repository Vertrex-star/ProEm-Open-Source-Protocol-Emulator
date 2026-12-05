// =============================================================================
// Project: ProEm - Open Source Protocol Emulator
// File: src/primitives/qspi_target.sv
// Module: qspi_target
// Type: Primitive
// Hierarchy: tt_um_vertrex_star_proem > protocol_emulator > qspi_target
// Submodules: none
// Author: Paul Vincent Bezzina
// Language: SystemVerilog
// Description: Quad-SPI host link (SPI mode 0, chip as target), full duplex on separate lanes: while CS_n is low, every rising
// edge of SCK moves one nibble in on IN[3:0] and one out on OUT[3:0], high nibble first. Bytes in go to the control unit;
// bytes out come from the return path, or 0x00 when it has none. SCK is oversampled, so it may run up to clk/6.
// =============================================================================

module qspi_target (
	input logic clk,
	input logic rst_n,
	input logic enable,
	input logic sck,
	input logic cs_n,
	input logic [3:0] din,
	input logic tx_avail,
	input logic [7:0] tx_byte,

	output logic tx_take,
	output logic [3:0] dout,
	output logic [7:0] rx_data,
	output logic rx_valid
);

// SCK, CS_n and the four input lanes go through the same two-flop synchroniser, so a nibble is sampled with the SCK edge
// that clocked it (the host changes the lanes on the falling edge, half a period earlier).
logic [5:0] pinSync;
logic [5:0] pinStable;
logic sckS;
logic csS;
logic [3:0] dinS;
logic sckPrev;
logic activePrev;
logic active;
logic rise;
logic csFall;
logic complete;
logic byteStart;
logic phase;
logic [3:0] highNibble;

// Bytes out: hold is the byte on the wire, from its first nibble to its last; nxt is the next byte, taken from the return path
// as soon as there is room. A byte counts as sent only when its last nibble has been clocked out, so a transaction that ends
// part-way through a byte sends that byte again, from its first nibble, in the next one.
logic [7:0] hold;
logic holdReal;
logic [7:0] nxt;
logic nxtValid;

assign {csS, sckS, dinS} = pinStable;
assign active = enable && !csS;
assign rise = active && sckS && !sckPrev;
assign csFall = active && !activePrev;
assign complete = rise && phase;
assign byteStart = csFall || complete;
assign tx_take = enable && tx_avail && !nxtValid;
assign dout = phase ? hold[3:0] : hold[7:4];

always_ff @(posedge clk or negedge rst_n) begin
	if (!rst_n) begin
		pinSync <= 6'b100000;
		pinStable <= 6'b100000;
		sckPrev <= 1'b0;
		activePrev <= 1'b0;
		phase <= 1'b0;
		highNibble <= '0;
		rx_data <= '0;
		rx_valid <= 1'b0;
		hold <= '0;
		holdReal <= 1'b0;
		nxt <= '0;
		nxtValid <= 1'b0;
	end else begin
		pinSync <= {cs_n, sck, din};
		pinStable <= pinSync;
		sckPrev <= sckS;
		activePrev <= active;
		rx_valid <= 1'b0;

		// Bytes in: two nibbles per byte; a byte cut short by CS_n going high is dropped.
		if (!active) begin
			phase <= 1'b0;
		end else if (rise) begin
			if (phase) begin
				rx_data <= {highNibble, dinS};
				rx_valid <= 1'b1;
				phase <= 1'b0;
			end else begin
				highNibble <= dinS;
				phase <= 1'b1;
			end
		end

		// Bytes out: at the start of each byte, resend a byte that was cut short, else send the waiting byte, else 0x00.
		if (byteStart) begin
			if (holdReal && !complete) begin
				hold <= hold;
			end else if (nxtValid) begin
				hold <= nxt;
				holdReal <= 1'b1;
			end else begin
				hold <= 8'h00;
				holdReal <= 1'b0;
			end
		end
		if (byteStart && !(holdReal && !complete) && nxtValid) begin
			nxtValid <= 1'b0;
		end else if (tx_take) begin
			nxt <= tx_byte;
			nxtValid <= 1'b1;
		end
		if (!enable) begin
			holdReal <= 1'b0;
			hold <= 8'h00;
		end
	end
end

endmodule
