# Historical E11-only reconstruction script retained for early run provenance.
# Supported project entry point: ../../scripts/create_vivado_project.tcl (e11).
# Historical behavior is preserved below.
# Source files stay under project_E11.srcs; generated Vivado state is disposable.

# Do not call `file normalize` here. Vivado 2024.1 on Windows expands an 8.3
# path back to the Unicode long name and corrupts Chinese path components.
# Invoke this script through the project's 8.3 path when its long path is not
# ASCII-only.
set script_dir  [file dirname [info script]]
set project_dir [file dirname $script_dir]
set vivado_dir  [file join $project_dir vivado]
set source_dir  [file join $project_dir project_E11.srcs sources_1 new]
set sim_dir     [file join $project_dir project_E11.srcs sim_1 new]

proc collect_files {root patterns} {
    set result {}
    foreach entry [glob -nocomplain -directory $root *] {
        if {[file isdirectory $entry]} {
            set result [concat $result [collect_files $entry $patterns]]
        } else {
            foreach pattern $patterns {
                if {[string match $pattern [file tail $entry]]} {
                    lappend result $entry
                    break
                }
            }
        }
    }
    return [lsort -dictionary $result]
}

set design_files [collect_files $source_dir {*.sv *.v *.vh}]
set sim_files    [collect_files $sim_dir    {*.sv *.v *.vh}]

if {[llength $design_files] == 0} {
    error "No design sources found under $source_dir"
}
if {[llength $sim_files] == 0} {
    error "No simulation sources found under $sim_dir"
}

# Keep Vivado-generated project state below `vivado/`. Never create a project
# directly beside the preserved `project_E11.srcs` source-of-truth directory:
# Vivado treats `<project>.srcs` as disposable generated state when `-force`
# is used.
file mkdir $vivado_dir
create_project project_E11 $vivado_dir -part xc7a35tcpg236-1 -force
set_property target_language Verilog [current_project]
set_property simulator_language Mixed [current_project]

add_files -norecurse -fileset sources_1 $design_files
add_files -norecurse -fileset sim_1 $sim_files
set_property file_type {SystemVerilog} [get_files -of_objects [get_filesets sources_1] *.sv]
set_property file_type {SystemVerilog} [get_files -of_objects [get_filesets sim_1] *.sv]
set_property file_type {Verilog Header} [get_files -of_objects [get_filesets sources_1] *.vh]

# A deterministic default; regression scripts override the simulation top per run.
set_property top Decode_systolic_16x16_top [get_filesets sources_1]
set_property top tb_decode256_nsweep_16x16 [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

set_property source_mgmt_mode All [current_project]
# `create_project` already owns this XPR and project-changing commands persist
# into it. `save_project_as` with the same path is an error in Vivado 2024.1.

puts "E11_PROJECT_CREATED=[file join $vivado_dir project_E11.xpr]"
puts "E11_DESIGN_FILE_COUNT=[llength $design_files]"
puts "E11_SIM_FILE_COUNT=[llength $sim_files]"
close_project
