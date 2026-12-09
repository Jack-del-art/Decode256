# Decode256 2x128 ASAP7 timing calibration

This directory is a calibration candidate, not a replacement for the archived
500 ps pilot result.

- Top: `Decode_systolic_2x128_top`
- Process: ASAP7
- Corner: `TC`
- Candidate clock period: 3000 ps (333.33 MHz)
- I/O delay assumption: 20% of the period (600 ps)
- Clock uncertainty assumption: 100 ps
- Input transition assumption: 50 ps
- Output load assumption: 5 fF
- Core utilization/aspect ratio/margin: 40% / 1 / 2 um
- Placement density: 0.65

The I/O values are explicit core-comparison assumptions because no chip-level
interface budget was supplied.  Use exactly the same values for every shape,
or replace them with one common system-level budget before any full five-shape
run.  Do not combine metrics from this calibration with the archived 500 ps
pilot in one comparison table.

Run only through global routing first.  Continue to detailed routing when all
of the following are true:

```text
unconstrained endpoints = 0
setup WNS >= 0
hold WNS >= 0
max slew violations = 0
max capacitance violations = 0
```
