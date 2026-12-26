# How the repository is laid out

Back to the [README](../../README.md).

```
info.yaml           Tiny Tapeout project file: title, tiles, source list, pin names
src/
  top/              tt_um_vertrex_star_proem.sv  Tiny Tapeout top level (pin map)
                    protocol_emulator.sv         chip core
                    protocol_emulator_inst.sv    instantiation template
  core/             emulator_channel, control_unit, line_codec, entry_dispatch, return_path
    frame_chain/    frame_chain and its blocks (START, headers, router, MAIN, END, watchdog,
                    branch_unit, crc_unit)
  primitives/       uart_rx, uart_tx, host_fifo, frame_buffer
  files.f           file list in compile order
  config.json       LibreLane settings used by the Tiny Tapeout GDS flow
test/               cocotb test (tb.v, test.py), runs on RTL and on the gate-level netlist
sim/                pin-level test bench (bench.h) and the tests (t_*.cpp)
  verilator/        adapter that runs the same tests on Verilator, for coverage
host/               Python host library (proem_host.py), assembler (proem_asm.py), disassembler, how to drive the chip
  examples/         twelve example programs (.pasm)
formal/             formal proofs (SymbiYosys): harnesses and .sby files
lean/               Lean 4 proofs of the reference properties, for every size
lint/               waivers.vlt, the reviewed Verilator warnings
scripts/            run.sh (all tests + synthesis), lint.sh, coverage.sh, sigrok_check.py,
                    formal.sh (all proofs), synth_ihp.sh (IHP area), sta.sh (timing estimate),
                    docs.sh (build the PDFs)
gds/                the layout (GDS, LEF), layout images and a results summary
docs/               every document as a PDF (README.md lists them), info.md (datasheet page)
  latex/            the LaTeX source of each PDF (build with scripts/docs.sh)
  images/           architecture diagram and layout picture
  diagram/          diagram generator (make_diagram.py) and its fonts (SIL OFL)
.github/workflows/  gds (Tiny Tapeout GDS, precheck, gate-level test, viewer; when the hardware changes, or by hand), test (cocotb),
                    docs (datasheet check), sim (every pin-level test, sigrok, lint), formal (every proof),
                    lean (Lean proofs)
```

Module hierarchy:

```
tt_um_vertrex_star_proem                   src/top
└── protocol_emulator                      src/top
    ├── uart_rx                            src/primitives
    ├── control_unit                       src/core
    ├── emulator_channel (A and B)         src/core
    │   ├── host_fifo                      src/primitives
    │   ├── line_codec                     src/core
    │   ├── frame_chain                    src/core/frame_chain
    │   │   ├── first_counter, header_counter (x6), start_router
    │   │   ├── main_counter, end_counter, watchdog
    │   │   ├── branch_unit, crc_unit
    │   │   └── frame_buffer               src/primitives
    │   └── entry_dispatch                 src/core
    └── return_path                        src/core
        └── uart_tx                        src/primitives
```

Every file starts with a header: file, module, type (top level, core RTL or primitive), place in
the hierarchy, submodules, author, and a description line.
