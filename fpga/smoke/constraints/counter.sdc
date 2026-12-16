# TEMPORARY (subaya build 7.B acceptance): 2000 MHz, which must FAIL timing; reverted in the next commit.
create_clock -name {clk} -period 0.5 [get_ports {clk}]
