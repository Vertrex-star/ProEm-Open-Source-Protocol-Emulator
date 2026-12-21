# =============================================================================
# Project: ProEm - Open Source Protocol Emulator
# File: scripts/codec_faults.py
# Type: Script: targeted faults for the line codec's data path proof
# Author: Paul Vincent Bezzina
# Language: Python
# Description: Plants one fault at a time in line_codec.sv (a wrong NRZI toggle, a stuff bit one late, the two end-of-packet
# bugs v0.7.5 fixed, and so on) and checks that formal/line_codec_data.sby catches it with its helper invariants switched off,
# so only the statements about the pads and the decoded bits count. Bounded search: every fault shows within 45 clocks.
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
]

def check(k):
	name, task, old, new = FAULTS[k]
	rtl = open(os.path.join(ROOT, "src", "core", "line_codec.sv")).read()
	if rtl.count(old) != 1:
		return name, task, "the original text is not in line_codec.sv exactly once"
	work = os.path.join(OUT, str(k))
	os.makedirs(work, exist_ok=True)
	open(os.path.join(work, "line_codec.sv"), "w").write(rtl.replace(old, new))
	sby = open(os.path.join(ROOT, "formal", "line_codec_data.sby")).read()
	sby = "\n".join(l for l in sby.split("\n") if "connect -set" not in l or "peek_strobe" in l)
	sby = sby.replace("read -formal", "read -formal -D MUTATION").replace("mode prove", "mode bmc").replace("depth 4\n", "depth 45\n")
	sby = sby.replace("../src/core/line_codec.sv", "line_codec.sv")
	sby = re.sub(r"\nline_codec_data_formal.sv\n*$", "\n" + os.path.join(ROOT, "formal", "line_codec_data_formal.sv") + "\n", sby)
	open(os.path.join(work, "fault.sby"), "w").write(sby)
	log = subprocess.run(["sby", "-f", "fault.sby", task], cwd=work, capture_output=True, text=True).stdout
	found = re.search(r"failed assertion .* in step (\d+)", log)
	if found:
		return name, task, "caught at clock " + found.group(1)
	return name, task, "NOT CAUGHT" if "DONE (PASS" in log else "ERROR, see " + work


with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
	results = list(pool.map(check, range(len(FAULTS))))
for r in results:
	print("%-32s %-8s %s" % r)
caught = sum("caught at" in r[2] for r in results)
print("%d of %d faults caught" % (caught, len(FAULTS)))
sys.exit(caught != len(FAULTS))
