#!/usr/bin/env python3
"""Check the two-state popcount identity by induction over the RTL tree."""

from pathlib import Path


rtl = (Path(__file__).resolve().parents[1]
       / "rtl/e11/decode_256/decode256_col_count_256.sv").read_text()
compact = "".join(rtl.split())
equations = (
    "for(genvarbit_index=0;bit_index<256;bit_index++)",
    "active=1'b0;if(mask[bit_index])active=1'b1;",
    "assigntree[256+bit_index]={8'b0,active};",
    "for(genvarlevel=1;level<=8;level++)",
    "localparamintNODES=256>>level;",
    "for(genvarindex=0;index<NODES;index++)",
    "localparamintNODE=NODES+index;",
    "wire[level:0]sum;",
    "assignsum={1'b0,tree[2*NODE][level-1:0]}+{1'b0,tree[2*NODE+1][level-1:0]};",
    "assigntree[NODE]={{(8-level){1'b0}},sum};",
    "assigncount=tree[1];",
)
if any(equation not in compact for equation in equations):
    raise SystemExit("Counter RTL differs from the equations checked by this proof.")

leaves = {256 + i: 1 << i for i in range(256)}
pairs = 0
for level in range(1, 9):
    child_limit = 1 << (level - 1)
    parent_mask = (1 << (level + 1)) - 1
    for left in range(child_limit + 1):
        for right in range(child_limit + 1):
            exact = left + right
            if (exact & parent_mask) != exact or exact > 2 * child_limit:
                raise SystemExit(f"Sum does not fit at level {level}")
            pairs += 1
    for node in range(256 >> level, 512 >> level):
        left, right = leaves[2 * node], leaves[2 * node + 1]
        if left & right:
            raise SystemExit(f"Overlapping leaf sets at node {node}")
        leaves[node] = left | right
if leaves[1] != (1 << 256) - 1:
    raise SystemExit("Root does not cover all 256 bits.")

# Every leaf is 0 or 1. Each parent sums disjoint child counts exactly, so the
# 9-bit root equals a serial count of all leaves for every binary input mask.
print(f"PASS count induction: 256 disjoint leaves, 8 levels, {pairs} subcount pairs")
