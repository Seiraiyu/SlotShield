# Every open `bug` on Seiraiyu/RyuSimAlt against our code (ss 2W.B; scratch, never merged)

Read 2026-12-28 and 2026-12-29 at main 19772d8, ss-5b 3ff202a, ss-5c 0fe072c, ss-6d ac833ab (its SystemVerilog is main's) and the vendored uvm-core 2020.3.1. The measurements are on RyuSim 2.4.2-9b1369c.

115 issues: 66 dropped, 43 not exposed, 3 backdoor probe only, 1 open for the 8 engine modules until 2.4.3, 1 cannot be audited, 1 exposed: stimulus only.

| Issue | Verdict | Why |
|---|---|---|
| #1043 A class's nonblocking write through a virtual interface is not seen at its update: a zero-width pulse is lost, iff sees a later value | not exposed | no class of ours or of uvm-core makes a nonblocking write through a virtual interface, under any name; our drivers assign with `=`. No event control has an `iff`, no interface has a task, and there are no clocking blocks. The nonblocking writes in our interfaces are in their own always_ff blocks. uvm-core's only class-side one is a static variable (uvm_globals.svh:516). Read by scan at main 1b143e1, ss-5c b68645b and ss-6d ac833ab; the scan (nbavif.py) finds the issue's own case |
| #1014 repeat (expr) evaluates its count before every iteration: a loop that changes the count runs the wrong number  | exposed: stimulus only | three random waits redraw the count each iteration, so they are shorter than written: ss_pcie_irq_tb.sv:227, ss_dma_tb.sv:648, ss_axi_mst_driver.svh:26 (measured: README). No check, KAT vector or expected value depends on them. Every other count (14 parameters, 2 task arguments, 19 in uvm-core) is not changed by its body |
| #919 VeeR EL2 Dhrystone: 4-state x-init route runs 627,224 cycles vs 355,033 on 2-state and Verilator (same minstre | cannot be audited | its cause is unknown: VeeR EL2 Dhrystone takes more cycles with x-init than two-state; no code shape to look for |
| #900 cpp route: an FF-written variable reads 0, not X, before its first write under x-init (two-state rule 8, IEEE  | not exposed | the 0 appears for registers fed only by constants (28572); our unreset pipelines read x there. RTL whose registers might be read unwritten: our plain benches stay green with --all-four-state, where every such register is x, and so does the whole engine on a quarter of each operation's NIST cases (30163, 30149, 30160, RTL of 40ba6df) |
| #975 A VPI deposit on a variable nobody reads comes back after the design has written it again | backdoor probe only | the probe deposits on o_data; o_data is a flop and the bench reads it; the bug needs a combinational variable nobody reads. 22970 stands |
| #974 VPI: reading a string variable returns an old value when nothing in the design ran since the write | backdoor probe only | string reads by VPI; the probe reads no string. 22970 stands |
| #973 VPI: a write to a register in the same time step as its clock edge survives the edge | backdoor probe only | uvm_hdl_* is used only by ss_backdoor_probe_test; it deposits at time 100, a falling clock edge; the DUT uses rising edges. 22970 stands |
| #1035 Static class member initializers run at first use instead of before time 0, or never | not exposed | nothing goes missing without an error. uvm-core registers types through static initialisers (uvm_registry.svh:660), but the first use of any static member runs all of them, and run_test uses one before it looks the test up. We create by type everywhere; only the test is found by name, and a missing one ends in UVM_FATAL (neg-uvm-bogus-test, 29506). Other initial values in uvm-core are constants or idempotent registrations |
| #1034 A class at file scope that nothing names is dropped: a UVM test beside the top module is never registered (run | not exposed | every class of ours that UVM creates is in a package; the one outside, the memory model bridge in ss_dma_uvm_tb, is inside its module, which creates it by type |
| #1027 Default schedule: two blocking writes in one step can show an edge on a net computed from both | not exposed | the only edge net computed from two bench signals is rst_b = rst_n && twin: twin can only fall, at time 0 while rst_n is 0, and rst_n rises later on its own, so there is no value in between |
| #1023 Hierarchical reference into a generate loop that does not start at 0 reaches the wrong instance, silently | not exposed | every genvar loop of ours starts at 0 and steps by 1 (main, ss-5b, ss-5c, ss-6d, ss-2w-b); uvm-core has no generate loop |
| #1017 Default schedule: a net of an interface can show an edge at time 0 that no driver made | not exposed | needs a net member in an interface; our four interfaces (and ss-5b's) have only logic members and inputs |
| #1016 VPI access to an array element after a whole-array assignment from a temporary uses freed memory (write lost,  | not exposed | the only VPI user is ss_backdoor_probe_test: it touches o_data, a packed logic [7:0] flop, and o_valid, one bit; no array. 22970 stands |
| #1013 A function called with constant arguments can be folded at compile time: its $display output is lost and a $sw | not exposed | ours: 169 non-void functions, 12 with an effect the evaluator could ignore; none is folded: each reads or writes state outside itself, or gets a variable argument, or both. uvm-core: singletons, reports and the name cache use class or static objects. Our shapes measured right (28772): plusarg, $fopen, package counter, singleton, bench-memory read. The result contract (ss_tb_pkg) writes package counters and reports by $error |
| #1009 Wrong value at time 0: an input on a tran net, beside an instance on a child-driven net with an inout port | not exposed | no tran, inout, supply, pull or undriven-net reader |
| #1004 An always_ff write to a forced variable wakes its readers and gives a false edge | not exposed | no force, release, assign/deassign statement anywhere |
| #1001 A continuous assignment that calls a function with a side effect runs more than once at time 0 for one operand | not exposed | 8 assigns call a function; all 8 functions are pure |
| #997 An always block that waits on a constant inout port, an undriven or supply net, or a partly constant input doe | not exposed | only two always @(list) blocks, both on wipe-check variables that change; no always @* |
| #996 The first run of a block in a combinational cycle reads an undriven net as 0, not z | not exposed | no combinational-cycle warning in the logs read |
| #993 An always @* or always @(list) block whose input is a constant never runs at time 0 | not exposed | only two always @(list) blocks, both on wipe-check variables that change; no always @* |
| #991 A write made by a wait condition's function does not wake the always_comb blocks that read it | not exposed | no wait condition calls a function |
| #986 A nonblocking write in an initial block is never committed when no process of the module waits | not exposed | no nonblocking write in an initial block |
| #985 A 4-state function that never assigns its result returns 0, not x | not exposed | every non-void function of ours assigns its result. uvm-core: only DPI wrappers, strings and class handles |
| #982 An edge list with a plain bit or packed member (@(posedge clk or ctl[0])) wakes on any bit of the variable | not exposed | no edge list has a term without an edge keyword |
| #979 always_comb never wakes for a part of an element when it writes another part of it | not exposed | no always_comb writes one part of a variable and reads another part |
| #978 always_comb runs when an unread part of a packed array or struct changes (IEEE 9.2.2.2.1) | not exposed | no always_comb has a side effect, so an extra run changes nothing |
| #968 cpp route: a forced flop output makes false events and edges at each clock edge | not exposed | no force, release, assign/deassign statement anywhere |
| #967 Silent: an out-of-range variable index on a packed struct member writes into the neighbouring member | not exposed | 6 indexed member writes, all in range, on class objects, or unused (first audit) |
| #965 Two changes of a register in one time slot are lost when its clock goes through an assign | not exposed | no wait on a design or checker register; wipe-check shape measured with 1 and 2 instances (28181, 28182, 28209) |
| #964 A zero-width pulse on a child's output port does not reach a waiter in the parent | not exposed | no wait on a pulse of a child output; every wait is on a clock, a reset or the wipe-check nets |
| #953 cpp route: a testbench waiting on an assigned derived clock samples the flop's new value | not exposed | no bench waits on a derived clock |
| #951 A testbench nonblocking write overrides a later clocked nonblocking write in the same time slot | not exposed | no nonblocking bench write to a design variable, no #0 |
| #950 @(posedge v) inside a process on a multi-bit value counts zero-to-nonzero, not the LSB edge | not exposed | every @(edge X) in a process is on a 1-bit clock |
| #949 always @(posedge v) on a whole vector never fires when another block waits on an edge of a bit of v (cpp route | not exposed | no edge event on one bit of a vector |
| #948 always_comb writing a [0:N] vector bit by bit stores the bits reversed, silently (cpp route) | not exposed | no ascending packed range in our code |
| #947 release and deassign re-run unrelated always_comb blocks and make false edges | not exposed | no force, release, assign/deassign statement anywhere |
| #946 always @(posedge X) on an array element, struct member, packed 2-D select or part-select waits on the wrong bi | not exposed | every always edge term is a plain 1-bit name; vif.clk edges are all inside processes, which #946 says are right; measured 10 of 10 (28572) |
| #939 always @(posedge p) runs twice per edge when another clocked block writes p with a blocking assignment | not exposed | no clock or reset is written by a blocking write in a clocked block; benches use always #5 clk = ~clk or an initial loop |
| #937 A >>> constant shift amount of 2^32 or more is truncated: a >>> 33'h1_0000_0000 returns a | not exposed | no >>> |
| #935 A pulse on one bit of a vector is lost when the same run then writes another bit: @(posedge p[0]) never wakes | not exposed | no wait on a pulse of a child output; every wait is on a clock, a reset or the wipe-check nets |
| #934 repeat (n) with a negative n runs the body instead of skipping it | not exposed | 14 repeat counts are not literals; all are positive parameters or unsigned |
| #933 A nonblocking write to part of a vector or memory element turns z into x | not exposed | no z in our code |
| #932 A signed 2-state array index (int, byte, shortint, signed cast) is treated as unsigned: negative indexes read  | not exposed | no sized cast of a signed variable in an index; i-1 and k-1 start at 1; -1 "not found" values are tested before use |
| #931 x \|\| w and x && w give 0 instead of x when one operand is wider than one bit | not exposed | no bare multi-bit operand of \|\| or && |
| #930 A task formal named X_ hides the module signal X: d = d_ silently assigns the signal to itself | not exposed | no identifier of ours ends in _. Class fields are affected too (28600), which the issue does not say. In uvm-core only process_container_c has the shape, and it is compiled only for Xcelium/INCA |
| #905 always_comb runs twice on one input change when an always @(...) process reads the same variable (IEEE 9.2.2.2 | not exposed | only two always @(list) blocks, both on wipe-check variables that change; no always @* |
| #904 cpp route: force on a net driven by a child always_ff output has no visible effect (IEEE 10.6.2) | not exposed | no force, release, assign/deassign statement anywhere |
| #903 A child always_comb writing a ref port never reaches the parent (reads x) | not exposed | no ref port |
| #893 enum next(N)/prev(N) ignore the count; non-member value returned unchanged (cpp route) | not exposed | no enum next() or prev() |
| #878 Nested-definition keying checks only the immediate instantiating body (a module declared in outer, instantiate | not exposed | no nested module |
| #1033 --2state: a net fed only through a switch counts as undriven where an assignment passes it on (silent) | dropped | --2state only, and it needs a switch; we use neither |
| #1031 The two-state and four-state gates pass fixtures whose two legs ran the same build | dropped | RyuSim's own tests and scripts |
| #1030 --2state: a force on a net does not reach the inout port of the module that drives it | dropped | --2state only, and it needs a force and an inout port; we use none of the three |
| #1029 --2state: a force on a net resolved by strength does not reach the inout port of a module that drives it (sile | dropped | --2state only, and it needs a force and an inout port; we use none of the three |
| #1026 A package class calling an interface task through a virtual interface doesn't build unless a module calls the  | dropped | compile-time, so loud |
| #1025 Writing an interface variable through a virtual interface doesn't build in a module with no delays (__ryu_w6_s | dropped | compile-time, so loud |
| #1024 A queue, associative array or dynamic array of virtual interfaces is refused | dropped | compile-time, so loud |
| #1022 Clocking drive of a 1-bit output with a bit select (v.cb.req <= w[0]) does not build: no viable conversion fro | dropped | compile-time, so loud |
| #1021 always @* that reads a parent module's variable by module name does not build: member access into incomplete t | dropped | compile-time, so loud |
| #1020 Silent: an assign by hierarchical name onto a net with a switch does not cross the switch | dropped | needs a tran or tranif switch; we have none |
| #1019 --threads: a struct member of an interface reads z when one assign drives its fields and a local net | dropped | --threads only; no run passes it |
| #1018 --threads: a force on a net of an interface does not wake the blocks that read it | dropped | --threads only; no run passes it |
| #1015 Silent: a pad module used on a tranif bus and on an ordinary pin does not drive the bus (stays z) | dropped | needs a tran or tranif switch; we have none |
| #1012 VPI: a plain vpi_put_value on a child's net port does nothing, silently, with --threads | dropped | --threads only; no run passes it |
| #1011 IEEE 1735: an error message prints a protected net's name; an assign to a child's net by path inside protected | dropped | IEEE 1735 protected text; we have none |
| #1010 --threads: silent wrong value in a chain of sibling instances that runs against the instance order | dropped | --threads only; no run passes it |
| #1008 --threads: an escaped name in an event control by path is not escaped in the generated C++ string | dropped | --threads only; no run passes it |
| #1007 --threads: a false edge at time 0 on every instance of a module when one instance is on a net with strengths | dropped | --threads only; no run passes it |
| #1006 cpp route: a callback's write reaches some blocks of the next nonblocking batch and misses others | dropped | needs a VPI or cocotb client that registers callbacks or drives signals; we have none |
| #1005 The never-written-x warning is missing when another scope has a written signal of the same name | dropped | a diagnostic only, the value is right |
| #1003 $finish(n) with a variable passes the front end and then fails the C++ build (IEEE 1800-2023 20.2) | dropped | compile-time or crash, so loud |
| #1002 ryusim-route.json names an unsupported construct inside IEEE 1735 protected text that stderr withholds | dropped | IEEE 1735 protected text; we have none |
| #1000 --threads: a NaN on a real net stops the run at time 0 with 'did not settle' | dropped | --threads only; no run passes it |
| #999 --threads: a net driven by a function with a side effect sees a false edge at time 0 | dropped | --threads only; no run passes it |
| #995 A block runs again for a write its own assertion callback made to its event list or with vpi_put_value | dropped | needs a VPI or cocotb client that registers callbacks or drives signals; we have none |
| #994 An always_comb block misses a write from an assertion callback in a later block | dropped | needs a VPI or cocotb client that registers callbacks or drives signals; we have none |
| #992 --rtl-kernel=llvm: an always_comb block runs again for what its own assertion callback wrote | dropped | llvm kernel only; not in v2.4.2 or v2.4.3 |
| #990 VPI put on a register in an assertion callback survives the block's earlier nonblocking update | dropped | needs a VPI or cocotb client that registers callbacks or drives signals; we have none |
| #989 Compiling another design into a used output directory includes the old ryu.pkg_tasks.hpp and fails to build | dropped | compile-time or crash, so loud |
| #988 VPI release in a value-change callback on a clock puts the driver's old value back | dropped | needs a VPI or cocotb client that registers callbacks or drives signals; we have none |
| #987 A failed VCD or FST write (disk full) is not reported and the run exits 0 | dropped | trace file on a full disk; no verdict reads a trace |
| #984 --threads: always_latch beside an always @* that reads its own output stops with 'did not settle' | dropped | --threads only; no run passes it |
| #983 An escaped name that looks like an instance-array element (\u[0] ) fails the C++ build beside that array | dropped | compile-time or crash, so loud |
| #981 --threads: a net driven by a child's output port sees a false edge at time 0 | dropped | --threads only; no run passes it |
| #980 A force made in a value-change callback comes after the net has already changed | dropped | needs a VPI or cocotb client that registers callbacks or drives signals; we have none |
| #977 One DPI vpi_put_value onto a driven variable stops its toggle coverage for the rest of the run | dropped | toggle coverage; not used |
| #972 A combinational cycle of N members generates N² wake tests: XuanTie E902 needs over 4 GB to compile one file | dropped | speed, memory or cache size, no wrong value |
| #969 DPI export: main.cpp does not compile, 's_vpi_vecval' is ambiguous | dropped | compile-time or crash, so loud |
| #960 --2state: a constant expression with x digits is folded with four-state rules when its target is a two-state t | dropped | --2state only; no run passes it |
| #958 VPI: a cocotb write after RisingEdge(clk) reaches a flop on a divided clock in the same time step | dropped | needs a VPI or cocotb client that registers callbacks or drives signals; we have none |
| #957 Associative array first/next with a 1-bit key variable: generated C++ does not compile | dropped | compile-time or crash, so loud |
| #955 cpp route: a VPI-driven clock divided with a blocking assignment samples nonblocking updates too early | dropped | needs a VPI or cocotb client that registers callbacks or drives signals; we have none |
| #954 VPI: cbReadWriteSynch, cbReadOnlySynch and cbNextSimTime callbacks repeat until removed; a cbReadWriteSynch on | dropped | needs a VPI or cocotb client that registers callbacks or drives signals; we have none |
| #945 vpi_put_value with vpiIntVal on a real variable stores the integer's bit pattern, not its value | dropped | needs a VPI or cocotb client that registers callbacks or drives signals; we have none |
| #943 Array reduction methods with a with clause (sum/product/and/or/xor with (...)) fail codegen outside a constrai | dropped | compile-time or crash, so loud |
| #942 sort with (item.key % 4 + item.key) on a queue of unpacked structs fails codegen: unbound SymbolId ('item') | dropped | compile-time or crash, so loud |
| #941 --threads: an operand without an edge keyword in a mixed event list (@(posedge x or v)) is tested as posedge o | dropped | --threads only; no run passes it |
| #940 The precompiled-header cache (~/.cache/ryusim/pch) is never evicted: 21 GB on one box | dropped | speed, memory or cache size, no wrong value |
| #938 A constant 1'bx condition in ?: makes generated C++ that does not compile | dropped | compile-time or crash, so loud |
| #936 $sscanf into a queue element fails the C++ build (no matching function sv_sscanf) | dropped | compile-time or crash, so loud |
| #925 Package task with only fork...join_none, called from an interface task, refused as 'task with timing controls  | dropped | compile-time or crash, so loud |
| #922 Diagnostic: 'combinational cycle' warning for an element-wise OR chain over an unpacked array in a generate (n | dropped | a diagnostic only, the value is right |
| #916 FST writer keeps every value change in RAM until exit: --trace-fst RSS grows linearly with simulated time | dropped | speed, memory or cache size, no wrong value |
| #915 Package function with a static local that calls a package DPI-C import: generated C++ does not declare the imp | dropped | compile-time or crash, so loud |
| #913 hier-ref-binding(A3): interface function calling a module function is refused when reached through a virtual i | dropped | compile-time or crash, so loud |
| #912 Package function returning a virtual interface is refused at codegen ("type kind 17 not lowered") | dropped | compile-time or crash, so loud |
| #902 clocking_region_invariants: make clean deletes its tracked perm*.sv files | dropped | RyuSim's own tests and scripts |
| #879 IEEE 1735 legacy-half scrub (<def>__slow/__evs/__vpi_src.cpp) runs only after a successful build | dropped | IEEE 1735 protected text; we have none |
| #877 Escaped module name made of identifier bytes but starting with a digit or $ (\1abc, \$x) gets an invalid C++ c | dropped | compile-time or crash, so loud |
| #876 scripts/identity_e17_canon.py self-check is stale: expects m_.data_, codegen emits (*m_).data_ | dropped | RyuSim's own tests and scripts |
| #872 Opt-in Unit_FtimeBudget fails: scripts/ftime_budget.py looks for build.ninja under <obj_dir>/build, the ninja  | dropped | RyuSim's own tests and scripts |
| #871 xuantie_e902 native bench has no program images (inst.pat/data.pat): TEST PASS cannot be measured | dropped | RyuSim's own tests and scripts |
| #870 Modules my_mod and myMod (legal, distinct) collide on one C++ class name MyMod | dropped | compile-time or crash, so loud |
| #831 constraints: $countones/$countbits over a wide random var with a sparse model set samples slowly (~0.3 s per r | dropped | speed, memory or cache size, no wrong value |
| #806 Intermittent clang 18.1.3 optimizer SIGSEGV on a generated class TU (uvm_smoke_12_runtest, Forced -march leg) | dropped | compile-time or crash, so loud |
| #773 Nondeterministic segfault at simulation start: core_shift_left default leg crashed right after cocotb init (v2 | dropped | compile-time or crash, so loud |

Three open issues without the bug label describe orders the standard leaves open: #966 (no process waits on a design register), #970 (no `iff`), #971 (no clocked block reads a value another module writes with a blocking assignment on the same edge). Not exposed.
