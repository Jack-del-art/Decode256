if {[info exists ::env(PLATFORM_TCL)] && $::env(PLATFORM_TCL) ne ""} {
    source $::env(PLATFORM_TCL)
}
foreach lib $::env(LIB_FILES) {
    read_liberty $lib
}
puts "DECODE256_POST_SYNTH_STA $::env(DECODE256_STA_ODB)"
read_db $::env(DECODE256_STA_ODB)
read_sdc $::env(DECODE256_STA_SDC)
if {[file exists $::env(PLATFORM_DIR)/setRC.tcl]} {
    source $::env(PLATFORM_DIR)/setRC.tcl
}

report_design_area
report_worst_slack -max
report_tns
puts "DECODE256_POST_SYNTH_GLOBAL_SETUP"
report_checks -path_delay max -group_path_count 1 -format full_clock_expanded \
    -fields {slew cap input net fanout}

set mask_ports [get_ports -quiet tile_col_mask*]
if {[llength $mask_ports] != 256} {
    error "Expected 256 tile_col_mask ports, got [llength $mask_ports]"
}
puts "DECODE256_POST_SYNTH_COL_MASK_SETUP"
report_checks -from $mask_ports -path_delay max -group_path_count 1 -format full_clock_expanded \
    -fields {slew cap input net fanout}
puts "DECODE256_POST_SYNTH_STA_DONE"
