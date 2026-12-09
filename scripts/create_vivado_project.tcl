# Vivado 2024.1 batch entry for the formal Decode256 designs.
if {$argc != 2} {
    error "Usage: vivado -mode batch -source scripts/create_vivado_project.tcl -tclargs c11|d11|e11 OUTPUT_DIR"
}
lassign $argv variant output
set repo [file dirname [file dirname [file normalize [info script]]]]
set output [file normalize $output]
if {[file exists $output]} {
    error "Choose a new project output directory: $output"
}
set common {csa3_2.sv fp16_unpack.sv lod.sv FMAC_accum_core.sv FMAC_finalizer.sv PE_fmac_accum.sv}
switch -- $variant {
    c11 {
        set family C11
        set rtl_names [concat $common {
            array_config.vh prefill_config.vh PE_result_tree.sv PE_Array_baseline_shared.sv
            A_skew.sv B_skew.sv Array_ctrl.sv Array_fmac_buffered_v3.sv Array_fmac_shared_prefill_top.sv
        }]
        set bench_names {prefill_tb_config.vh tb_PE_Array_shared_prefill.sv}
        set rtl_top Array_fmac_shared_prefill_top
        set sim_top tb_PE_Array_shared_prefill
    }
    d11 - e11 {
        set family [string toupper $variant]
        set rtl_names [concat $common {
            decode_256/decode256_config.vh decode_256/PE_result_tree_tagged_16.sv
            decode_256/PE_Array_decode_256_shared.sv decode_256/Decode_systolic_256_flat.sv
        }]
        foreach shape {1x256 2x128 4x64 8x32 16x16} {
            lappend rtl_names decode_256/Decode_systolic_${shape}_top.sv
        }
        set rtl_top Decode_systolic_16x16_top
        if {$variant eq "d11"} {
            set bench_names {
                decode_256/tb_decode256_m_sweep.sv decode_256/tb_decode256_m_sweep_wrappers.sv
                decode_256/tb_decode256_partial_rows_wrapper.sv
            }
            set sim_top tb_decode256_msweep_16x16
        } else {
            set bench_names {
                decode_256/tb_decode256_n_sweep.sv decode_256/tb_decode256_n_sweep_wrappers.sv
                decode_256/tb_decode256_k_sweep.sv decode_256/tb_decode256_k_formal_wrappers.sv
            }
            set sim_top tb_decode256_nsweep_16x16
        }
    }
    default {error "Unknown design family: $variant"}
}
proc source_paths {directory files} {
    set paths {}
    foreach file $files {
        set path [file join $directory $file]
        if {![file isfile $path]} {error "Missing source: $path"}
        lappend paths $path
    }
    return $paths
}
set source_root [file join $repo project_$family project_${family}.srcs]
set rtl [file join $source_root sources_1 new]
set sim [file join $source_root sim_1 new]
set design_files [source_paths $rtl $rtl_names]
set bench_files [source_paths $sim $bench_names]
set include_dirs [list $rtl $sim]
if {$variant ne "c11"} {lappend include_dirs [file join $rtl decode_256]}
create_project project_$family $output -part xc7a35tcpg236-1
set_property target_language Verilog [current_project]
set_property simulator_language Mixed [current_project]
foreach {fileset files top} [list sources_1 $design_files $rtl_top sim_1 $bench_files $sim_top] {
    add_files -norecurse -fileset $fileset $files
    set fs [get_filesets $fileset]
    set_property include_dirs $include_dirs $fs
    set_property top $top $fs
    update_compile_order -fileset $fileset
}
close_project
