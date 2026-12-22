# =============================================================================
# Project: ProEm - Open Source Protocol Emulator
# File: scripts/codec_faults.py
# Type: Script: targeted faults for the line codec's data proofs, the second pin's and the symbol coder's
# Author: Paul Vincent Bezzina
# Language: Python
# Description: Plants one fault at a time in line_codec.sv (a wrong NRZI toggle, a stuff bit one late, the two end-of-packet
# bugs v0.7.5 fixed, a clock half too short, a STOP left out, and so on) and checks that the matching proof (line_codec_data,
# line_codec_spi, line_codec_i2c, line_codec_target, line_codec_two or symbol_coder) catches it with its helper invariants
# switched off, so only the statements about the pads and the bits count. Bounded search: every fault shows within 50 clocks.
# =============================================================================

import concurrent.futures
import os
import re
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "build", "codec_faults")

FAULTS = [  # name, task that should catch it, original text, faulty text

	("nrzi first level", "send", "nrziLevel <= !nextData[0];", "nrziLevel <= nextData[0];"),
	("nrzi resumes inverted", "send", "nrziLevel <= nextData[0] ? nrziLevel : !nrziLevel;", "nrziLevel <= nextData[0] ? !nrziLevel : nrziLevel;"),
	("nrzi toggles on 1", "send", "nrziLevel <= nextBitValue ? nrziLevel : !nrziLevel;", "nrziLevel <= nextBitValue ? !nrziLevel : nrziLevel;"),
	("tx stuff one late", "send", "(txRunNew == stuffLen);", "(txRunNew == stuffLen + 4'd1);"),
	("tx stuff value", "send", "stuffValue = stuffAny ? !sendBit : 1'b0", "stuffValue = stuffAny ? sendBit : 1'b0"),
	("tx run after stuff", "send", "txRun <= stuffAny ? 4'd1 : 4'd0;", "txRun <= 4'd0;"),
	("tx run on mismatch", "send", "assign txRunNew = runMatchTx ? txRun + 1'b1 : (stuffAny ? 4'd1 : 4'd0);", "assign txRunNew = runMatchTx ? txRun + 1'b1 : 4'd0;"),
	("tx run not cleared", "send", "							txRun <= '0;\n							txRunValue <= 1'b0;", "							txRunValue <= 1'b0;"),
	("no stuff at entry end", "send", "assign entryDone = !willStuff && (leftAfter == 4'd0);", "assign entryDone = (leftAfter == 4'd0);"),
	("manchester swapped", "send", "(!sendBit ^ thomas) : (sendBit ^ thomas)", "(sendBit ^ thomas) : (!sendBit ^ thomas)"),
	("half late", "send", "assign halfDone = txCount >= half;", "assign halfDone = txCount > half;"),
	("bit one clock long", "send", "endOfBit = (txCount == div - 1'b1);\n	end else begin", "endOfBit = (txCount == div);\n	end else begin"),
	("v0.7.4 TP_IDL length", "send", "manchester ? (twoBits + {1'b0, div}) : twoBits", "twoBits"),
	("v0.7.4 glitch before TP_IDL", "send", "(manchester && eopEnable) ? 1'b1 : level;", "level;"),
	("se0 one line", "send", "assign pair_out = se0Out ? 1'b0 : !(level ^ inv);", "assign pair_out = !(level ^ inv);"),
	("no J after se0", "send", "level = pairCode ? 1'b0 : 1'b1;", "level = 1'b1;"),
	("msb of entry", "send", "nextBitValue = willStuff ? stuffValue : (entryDone ? nextData[0]", "nextBitValue = willStuff ? stuffValue : (entryDone ? nextData[1]"),
	("open drain pushes", "send", "assign data_out = openDrain ? 1'b0 : dataPin;", "assign data_out = dataPin;"),
	("rx nrzi inverted", "receive", "(lineA == lastSample)", "(lineA != lastSample)"),
	("rx last not reset on SE0", "receive", "lastSample <= (se0 || se1) ? 1'b0 : lineA;", "lastSample <= lineA;"),
	("rx unstuff early", "receive", "(nextRun == stuffLen) && in_frame", "(nextRun + 4'd1 == stuffLen) && in_frame"),
	("rx run after drop", "receive", "runCount <= stuffAny ? 4'd1 : 4'd0;\n			runValue <= bitValue;", "runCount <= 4'd0;\n			runValue <= bitValue;"),
	("rx run value after drop", "receive", "runCount <= stuffAny ? 4'd1 : 4'd0;\n			runValue <= bitValue;", "runCount <= stuffAny ? 4'd1 : 4'd0;"),
	("rx stuff error missed", "receive", "assign stuffBad = dropBit && (stuffAny ? (bitValue == runValue) : bitValue);", "assign stuffBad = dropBit && bitValue;"),
	("rx stuff bit kept", "receive", "assign goodBit = dataValid && !dropBit;", "assign goodBit = dataValid;"),
	("rx thomas ignored", "receive", "(lineA ^ thomas)", "lineA"),
	("rx SE1 accepted", "receive", "assign dataValid = strobe && !se0 && !se1;", "assign dataValid = strobe && !se0;"),
	("rx SE0 keeps run", "receive", "if (txBegin || (strobe && (se0 || se1))) begin", "if (txBegin) begin"),
	("rx inv ignored", "receive", "assign lineA = rawA ^ inv;", "assign lineA = rawA;"),

	# Faults for the clocked lines have a fifth field: the fault is planted at the first match after this text.
	("spi samples on the wrong edge", "spi", "(edgeSel == 2'd0) == !phaseAClock", "(edgeSel == 2'd0) != !phaseAClock", ""),
	("spi clock inverted in a bit", "spi", "phaseB ? !phaseAClock : phaseAClock", "phaseB ? phaseAClock : !phaseAClock", "T_BIT: begin\n\t\t\tlevel"),
	("spi mode 1/3 data changes early", "spi", "!phaseB) ? holdLevel : bitLevel", "!phaseB) ? bitLevel : bitLevel", ""),
	("spi first half one clock short", "spi", "txCount == div - 1'b1", "txCount == div - 2'd2", "if (generating && !phaseB) begin"),
	("spi second half one clock long", "spi", "clockHigh && (txCount == div - 1'b1)", "clockHigh && (txCount == div)", ""),
	("spi drives MOSI while reading", "spi", "sending && (state != T_READ) &&", "sending &&", ""),
	("spi read bit never sampled", "spi", "if (!sampleLeading) begin\n\t\t\t\t\t\t\tgenTick <= 1'b1;", "if (!sampleLeading) begin\n\t\t\t\t\t\t\tgenTick <= 1'b0;", "T_READ: begin\n\t\t\t\t\tif"),
	("spi written bit sampled late", "spi", "phaseB && txCount == '0 && sampleLeading", "phaseB && txCount == 22'd1 && sampleLeading", ""),
	("spi select drops mid-bit", "spi", "in_frame || sending || nextValid", "in_frame || nextValid", ""),
	("spi clock idles at wrong level", "spi", "i2c ? !i2cBusy : clockIdle", "i2c ? !i2cBusy : !clockIdle", ""),
	("spi bits out of order", "spi", "nextData[0] : dataAfter[0]", "nextData[0] : dataAfter[1]", ""),
	("spi entry sent twice", "spi", "shiftLeft <= nextLen;\n\t\t\t\t\t\t\tnextValid <= 1'b0;", "shiftLeft <= nextLen;", ""),
	("i2c ignores clock stretching", "i2c", "clockHigh = !openDrain || clockIn", "clockHigh = 1'b1", ""),
	("i2c half not restarted by stretch", "i2c", "txCount <= '0;", "txCount <= txCount + 1'b1;", "else if (generating && !clockHigh) begin"),
	("i2c START too short", "i2c", "if (step == 2'd1) begin", "if (step == 2'd0) begin", "T_START: begin"),
	("i2c no START before first bit", "i2c", "state <= T_START;", "i2cBusy <= 1'b1;", ""),
	("i2c repeated START left out", "i2c", "state <= T_REPEAT;", "nextValid <= 1'b0;", ""),
	("i2c repeated START: SDA early", "i2c", "level = (step < 2'd2);", "level = (step < 2'd1);", ""),
	("i2c repeated START: SCL late", "i2c", "(step == 2'd1) || (step == 2'd2)", "(step == 2'd2)", ""),
	("i2c repeated START: no stretch", "i2c", "step == 2'd1 && !clockHigh", "1'b0", "T_REPEAT: begin"),
	("i2c STOP left out", "i2c", "state <= T_STOP;", "packetActive <= 1'b0;", ""),
	("i2c STOP: SDA rises too early", "i2c", "level = (step == 2'd2);", "level = (step != 2'd0);", ""),
	("i2c STOP: no stretch", "i2c", "step == 2'd1 && !clockHigh", "1'b0", "T_STOP: begin"),
	("i2c SDA driven high", "i2c", "openDrain ? !dataPin", "openDrain ? 1'b1", ""),
	("i2c SCL driven high", "i2c", "clock_out = openDrain ? 1'b0", "clock_out = openDrain ? clockLevel", ""),
	("i2c SDA held while reading", "i2c", "openDrain ? 1'b1 : outIdle", "holdLevel", "T_READ: begin\n\t\t\tlevel"),
	("i2c SCL released between bits", "i2c", "i2c ? !i2cBusy : clockIdle", "1'b1", ""),
	("i2c read before SCL is high", "i2c", "txCount <= '0;", "txCount <= '0; genTick <= sampleLeading;", "end else if (!clockHigh) begin"),
	("target shifts on the sampling edge", "target", "shiftEdge = (edgeSel == 2'd1) ? clockRise : clockFall", "shiftEdge = (edgeSel == 2'd1) ? clockFall : clockRise", ""),
	("target samples on the wrong edge", "target", "(edgeSel == 2'd0 && clockRise)", "(edgeSel == 2'd0 && clockFall)", ""),
	("i2c target starts with SCL high", "target", "startWait = i2cTarget && !shiftEdge", "startWait = 1'b0", ""),
	("i2c target keeps SDA after a frame", "target", "packetActive && !(i2cTarget && openDrain)", "packetActive", ""),
	("target drives SDA high", "target", "openDrain ? !dataPin", "openDrain ? 1'b1", ""),
	("i2c START seen with SCL low", "target", "prevRaw && !rawA && clockIn && prevClock", "prevRaw && !rawA && prevClock", ""),
	("i2c STOP seen as SCL rises", "target", "!prevRaw && rawA && clockIn && prevClock", "!prevRaw && rawA && clockIn", ""),
	("target drives the clock", "target", "clock_oe = generating && (drive", "clock_oe = (drive", ""),
	("target entry sent twice", "target", "shiftLeft <= nextLen;\n\t\t\t\t\t\t\tnextValid <= 1'b0;", "shiftLeft <= nextLen;", ""),
	# the symbol coder (v0.8), in symbol_coder.sv
	('symbol levels reversed', "symbol", 'sendLevels = groupValid ? (holdRaw ? holdData : txRow[7:0])', 'sendLevels = groupValid ? (holdRaw ? holdData : {txRow[0], txRow[1], txRow[2], txRow[3], txRow[4], txRow[5], txRow[6], txRow[7]})'),
	('symbol state not advanced', "symbol", 'txState <= txRow[14:12];', 'txState <= txState;'),
	('state kept into the next frame', "symbol", "\t\t\tif (markNow) begin\n\t\t\t\ttxState <= '0;", '\t\t\tif (markNow) begin'),
	('state kept after a cancel', "symbol", "\t\t\tholding <= 1'b0;\n\t\t\ttxState <= '0;\n\t\t\trawSent", "\t\t\tholding <= 1'b0;\n\t\t\trawSent"),
	('raw count kept after a cancel', "symbol", "\t\t\ttxState <= '0;\n\t\t\trawSent <= '0;\n\t\t\tsentLevels <= 1'b0;\n\t\tend else", "\t\t\ttxState <= '0;\n\t\t\tsentLevels <= 1'b0;\n\t\tend else"),
	('one raw entry too few', "symbol", '(rawSent != rawEntries);\n\t\t\t\tholdLen', "(rawSent + 1'b1 != rawEntries && rawEntries != 3'd0);\n\t\t\t\tholdLen"),
	('raw length 0 counted', "symbol", "if (rawSent != rawEntries && send_len != 4'd0) begin", 'if (rawSent != rawEntries) begin'),
	('row picked by the wrong bit', "symbol", 'txRow = txTable[{txState, holdData[0]}]', 'txRow = txTable[{txState, holdData[1]}]'),
	('tail left out', "symbol", 'assign tailValid = markPending && !holding && sentLevels', "assign tailValid = 1'b0 && markPending && !holding && sentLevels"),
	('tail after a read frame', "symbol", "!holding && sentLevels && (tailLen != 4'd0) && (groups != 2'd2);", "!holding && (tailLen != 4'd0) && (groups != 2'd2);"),
	('end of frame before the tail', "symbol", "assign markNow = markPending && !holding && !(sentLevels && (tailLen != 4'd0));", 'assign markNow = markPending && !holding;'),
	('end of frame before the last bits', "symbol", 'assign markNow = markPending && !holding &&', 'assign markNow = markPending &&'),
	('entry taken after the end of frame', "symbol", 'send_ready = !holding && !markPending && !mark_in', 'send_ready = !holding && !mark_in'),
	('HALT ignored', "symbol", 'if (mark_in || halt_in) begin', 'if (mark_in) begin'),
	('entry reported early', "symbol", "groupEnds = {1'b0, groupTaken && lastBit}", "groupEnds = {1'b0, groupTaken}"),
	('entry never reported', "symbol", "groupEnds = {1'b0, groupTaken && lastBit}", "groupEnds = {1'b0, groupTaken && lastBit && !holdRaw}"),
	('cancel forgets the held entry', "symbol", "owedNext = owedNext + {3'd0, holding};", 'owedNext = owedNext;'),
	('cancel forgets a group', "symbol", "\t\t\towedNext = owedNext + {2'd0, endsNew};", '\t\t\towedNext = owedNext;'),
	('silent row at the end not counted', "symbol", "&& (groups == {1'b0, groupDone})) begin\n\t\towedNext = owedNext + 4'd1;", "&& (groups == {1'b0, groupDone})) begin\n\t\towedNext = owedNext;"),
	('receive levels swapped', "symbol", ': {rxState, level_view[pin]};', ': {rxState, !level_view[pin]};'),
	('receive table runs while sending', "symbol", 'if (!decoding || !line_free) begin', 'if (!decoding) begin'),
	('receive state not reset', "symbol", "if (!decoding || !line_free) begin\n\t\t\trxState <= '0;", 'if (!decoding || !line_free) begin\n\t\t\trxState <= rxState;'),
	('code error hidden', "symbol", 'code_error = level_error || rxBad;', 'code_error = level_error;'),
	('bit shown on the wrong pin', "symbol", 'view[pin] = rxBit;', 'view[0] = rxBit;'),
	('receive on a generated clock', "symbol", 'assign rxActive = rxOn && !generating;', 'assign rxActive = rxOn;'),
	('off state not wired through', "symbol", '\t\tsend_done = tx_done;\n\t\tmark_out = mark_in;', "\t\tsend_done = (owed != 4'd0);\n\t\tmark_out = mark_in;"),
	('SYMRX halves swapped', "symbol", "rxTable[{cfg_one[3:0], 1'b0}] <= cfg_two;", "rxTable[{cfg_one[3:0], 1'b0}] <= cfg_three;"),
	('raw count loaded early (found by t_symbol)', "symbol", 'rawSent != rawEntries);\n\t\t\t\tholdLen', "rawSent != rawEntries && !(rawSent == 3'd0 && !holdRaw && txState == 3'd0 && groups == 2'd0 && owed == 4'd0 && !sentLevels));\n\t\t\t\tholdLen"),
	# two-pin lines and two bits per level
	("two pins: pair pin gets the first bit", "symbol", "tx_two = {4'd0, sendLevels[7], sendLevels[5], sendLevels[3], sendLevels[1]}", "tx_two = {4'd0, sendLevels[6], sendLevels[4], sendLevels[2], sendLevels[0]}"),
	("two pins: raw length not halved", "symbol", "(twoPins ? {1'b0, holdLen[3:1]} : holdLen)", "holdLen"),
	("two pins: a wait loses its number", "symbol", "splitLevels = twoPins && !(groupValid && holdRaw && (holdLen == 4'd0))", "splitLevels = twoPins"),
	("two pins: receive pins swapped", "symbol", "{rxState[2:0], level_view[pin_two], level_view[pin]}", "{rxState[2:0], level_view[pin], level_view[pin_two]}"),
	("two pins: mode bit ignored", "symbol", "twoPins <= cfg_one[4];", "twoPins <= 1'b0;"),
	("second bit of a level lost", "symbol", "rxLater <= {rxRow[4], 1'b0};", "rxLater <= '0;"),
	("second bit is the first again", "symbol", "rxSecond <= rxRow[6]", "rxSecond <= rxRow[5]"),
	("second pin sends the first pin's bits", "two", "nextTwo <= tx_two;", "nextTwo <= tx_data;", ""),
	("second pin does not shift", "two", "shiftTwo <= shiftTwo >> 1;", "shiftTwo <= shiftTwo;", ""),
	("second pin skips a bit between entries", "two", "sendTwo <= entryDone ? nextTwo[0] : shiftTwo[1];", "sendTwo <= shiftTwo[1];", ""),
	("second pin idles low", "two", "twoLevel = idleHold ? holdTwo : outIdle;", "twoLevel = idleHold ? holdTwo : 1'b0;", ""),
	("second pin does not hold between entries", "two", "twoLevel = idleHold ? holdTwo : outIdle;", "twoLevel = outIdle;", ""),
	("second pin changes on the wrong clock edge", "two", "!sampleLeading && !phaseB) ? holdTwo : sendTwo;", "!sampleLeading && phaseB) ? holdTwo : sendTwo;", ""),
]

PROOFS = {"send": ("line_codec_data", "send"), "receive": ("line_codec_data", "receive"),
	"spi": ("line_codec_spi", "prove"), "i2c": ("line_codec_i2c", "prove"), "target": ("line_codec_target", "prove"), "symbol": ("symbol_coder", "prove"), "two": ("line_codec_two", "prove")}
RTL = {"symbol": "symbol_coder.sv"}      # every other kind is in line_codec.sv


def check(k):
	name, kind, old, new = FAULTS[k][:4]
	source = RTL.get(kind, "line_codec.sv")
	rtl = open(os.path.join(ROOT, "src", "core", source)).read()
	if len(FAULTS[k]) == 4:
		if rtl.count(old) != 1:
			return name, kind, "the original text is not in " + source + " exactly once"
		at = rtl.index(old)
	else:
		at = rtl.find(old, max(rtl.find(FAULTS[k][4]), 0)) if FAULTS[k][4] in rtl else -1
		if at < 0:
			return name, kind, "the original text is not in " + source
	work = os.path.join(OUT, str(k))
	os.makedirs(work, exist_ok=True)
	open(os.path.join(work, source), "w").write(rtl[:at] + new + rtl[at + len(old):])
	proof, task = PROOFS[kind]
	sby = open(os.path.join(ROOT, "formal", proof + ".sby")).read()
	sby = "\n".join(l for l in sby.split("\n") if "connect -set" not in l or "peek_strobe" in l or "peek_advance" in l)
	sby = sby.replace("read -formal", "read -formal -D MUTATION").replace("mode prove", "mode bmc").replace("depth 4\n", "depth 50\n").replace("prove: depth 3\n", "prove: depth 14\n")
	sby = sby.replace("../src/core/" + source, source)
	sby = re.sub(r"\n" + proof + r"_formal.sv\n*$", "\n" + os.path.join(ROOT, "formal", proof + "_formal.sv") + "\n", sby)
	open(os.path.join(work, "fault.sby"), "w").write(sby)
	log = subprocess.run(["sby", "-f", "fault.sby", task], cwd=work, capture_output=True, text=True).stdout
	found = re.search(r"failed assertion .* in step (\d+)", log)
	if found:
		return name, kind, "caught at clock " + found.group(1)
	return name, kind, "NOT CAUGHT" if "DONE (PASS" in log else "ERROR, see " + work


with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
	results = list(pool.map(check, [k for k in range(len(FAULTS)) if len(sys.argv) < 2 or FAULTS[k][1] in sys.argv[1:]]))
for r in results:
	print("%-34s %-8s %s" % r)
caught = sum("caught at" in r[2] for r in results)
print("%d of %d faults caught" % (caught, len(results)))
sys.exit(caught != len(results))
