# Stage 2 library, ideal clock and zero I/O delays. The sweep sets NETLIST.
# Some OpenSTA versions report a command error and return status 0 in batch mode.
if {[catch {
    read_liberty synthesis/sky130nm.lib
    set netlist synth.v
    if {[info exists ::env(NETLIST)]} { set netlist $::env(NETLIST) }
    read_verilog $netlist
    link_design rv_core
    create_clock -name clk -period 10.0 [get_ports clk]
    set_input_delay  0 -clock clk [delete_from_list [all_inputs] [get_ports clk]]
    set_output_delay 0 -clock clk [all_outputs]
    report_checks -path_delay max -format full_clock_expanded
    report_checks -path_delay min
    report_tns
    report_wns
    report_clock_min_period
} message]} {
    puts stderr "Timing analysis failed: $message"
    exit 1
}
