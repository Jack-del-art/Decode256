# Fixed systolic baseline

This baseline is the control architecture for the later small-M/decode study.
It is not intended to be a complete prefill accelerator.

## RTL structure

- `FMAC.sv`: preserved monolithic reference, with three additional raw
  carry-save snapshot outputs.
- `FMAC_finalizer.sv`: shared copy of the original stage5a..stage9 FP32
  conversion pipeline.
- `PE_fmac_accum.sv`: systolic PE wrapper exposing only the raw completed
  accumulator to the array.
- `PE_result_tree.sv`: pipelined one-hot result selector.
- `PE_Array_baseline_shared.sv`: rectangular, pre-skewed streaming array with
  one shared finalizer per column.

The first RTL regressions intentionally use 4x4 or similarly small arrays.
The 128x128 point is modeled analytically before full RTL elaboration.

## Reproducing the Prefill checks

Select `c11` in the [Vivado Tcl entry point](../scripts/create_vivado_project.tcl)
to build the shared Finalizer design and its `tb_PE_Array_shared_prefill` Testbench.
The [Stage 5 C11 XSim runner](stage5/run_c11_prefill16_xsim.ps1) provides a separate
array-boundary benchmark. The [Stage 5 experiment index](../README.md#正式实验与结果)
links the formal results and cross-architecture scripts.

Earlier scalar and 4×4 file lists referenced Testbenches absent from the
retained source tree. They are part of the private project history.

## 128x128 cycle model

```sh
python3 baseline_cycle_model.py --rows 128 --cols 128 --k-tile 128 \
  --k 4096 --n 4096 --csv baseline_cycles.csv
```

The model reports both conservative non-overlapped tile cycles and optimistic
ping-pong/pipelined tile cycles.  It currently models compute timing only.
SRAM/HBM bandwidth, bank conflicts, and back-pressure are deliberately left
for the next model revision.

## Known first-revision limits

- `FMAC` still treats idle beats as zero-valued work internally; a true clock
  enable/input-valid pipeline is not yet implemented.
- Only finite FP16 inputs are in scope.
- K tiles must remain on the same output tile so partial sums stay inside PE.
- The result tree is functionally scalable but its area at 128 rows must be
  measured before adopting it as the final physical output network.
- New files must be added to the Vivado project explicitly if Vivado is used;
  the Verilator file lists already include them.
