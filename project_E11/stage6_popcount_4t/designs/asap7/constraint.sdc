# Decode256 16x16 timing-calibration constraint.
# ASAP7/OpenROAD uses ps for time in this flow: 3000 ps = 3.0 ns.
set core_period_ps 3000
set io_delay_ps [expr {$core_period_ps * 0.20}]

set setup_clock_uncertainty_ps 100
set hold_clock_uncertainty_ps 0

set input_transition_ps 50
set output_load_ff 5

create_clock -name core_clk -period $core_period_ps [get_ports clk]
create_clock -name io_clk -period $core_period_ps

# Pre-CTS estimated clock latency. After CTS, core_clk uses its propagated
# clock-tree latency, while the virtual io_clk retains this value.
set io_clock_latency_ps 1200
set_clock_latency $io_clock_latency_ps [get_clocks {core_clk io_clk}]

set_clock_uncertainty -setup $setup_clock_uncertainty_ps \
    [get_clocks {core_clk io_clk}]
set_clock_uncertainty -hold $hold_clock_uncertainty_ps \
    [get_clocks {core_clk io_clk}]

set_clock_transition $input_transition_ps [get_clocks core_clk]

set timed_inputs [all_inputs -no_clocks]
set rst_port [get_ports rst_n]
set timed_inputs [lsearch -inline -all -not -exact $timed_inputs $rst_port]

set_input_delay  -max $io_delay_ps -clock io_clk $timed_inputs
set_input_delay  -min 0            -clock io_clk $timed_inputs
set_input_transition $input_transition_ps $timed_inputs

set_output_delay -max $io_delay_ps -clock io_clk [all_outputs]
set_output_delay -min 0            -clock io_clk [all_outputs]
set_load $output_load_ff [all_outputs]

set_false_path -from [get_ports rst_n]
