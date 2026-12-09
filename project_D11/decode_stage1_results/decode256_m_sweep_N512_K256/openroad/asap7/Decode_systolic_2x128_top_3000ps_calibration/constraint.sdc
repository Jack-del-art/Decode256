# Decode256 2x128 timing-calibration constraint.
# ASAP7/OpenROAD uses ps for time in this flow: 3000 ps = 3.0 ns.
set core_period_ps 3000
set io_delay_ps [expr {$core_period_ps * 0.20}]
set clock_uncertainty_ps 100
set input_transition_ps 50
set output_load_ff 5

create_clock -name core_clk -period $core_period_ps [get_ports clk]

# A virtual clock keeps block-boundary timing independent of the synthesized
# on-chip clock-tree insertion delay.  Both clocks have the same waveform and
# represent a synchronous surrounding system.
create_clock -name io_clk -period $core_period_ps
set_clock_uncertainty $clock_uncertainty_ps [get_clocks core_clk]
set_clock_uncertainty $clock_uncertainty_ps [get_clocks io_clk]
set_clock_transition $input_transition_ps [get_clocks core_clk]

set timed_inputs [remove_from_collection [all_inputs] [get_ports {clk rst_n}]]
set_input_delay $io_delay_ps -clock io_clk $timed_inputs
set_input_transition $input_transition_ps $timed_inputs
set_output_delay $io_delay_ps -clock io_clk [all_outputs]
set_load $output_load_ff [all_outputs]

# rst_n is an asynchronous control input, not a cycle-timed data input.
set_false_path -from [get_ports rst_n]
