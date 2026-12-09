#!/usr/bin/env python3
"""Check E11 Stage 3 formal K-sweep logs and produce the 35-row dataset."""

from __future__ import annotations

import argparse
import csv
import math
import re
from pathlib import Path


SHAPE_DIMS = {
    "1x256": (1, 256), "2x128": (2, 128), "4x64": (4, 64),
    "8x32": (8, 32), "16x16": (16, 16),
}
SHAPES = list(SHAPE_DIMS)
K_VALUES = [16, 32, 64, 128, 256, 512, 1024]
PILOT_K_VALUES = [64, 128, 256, 512]
FIELDS = [
    "shape", "ROWS", "COLS", "M", "K", "N", "tile_ii", "col_tiles",
    "tiles", "cycles", "useful_results", "emitted_results", "pe_slots",
    "useful_macs", "mac_per_cycle", "spatial_utilization",
    "end_to_end_utilization", "spatial_utilization_ppm",
    "end_to_end_utilization_ppm", "a_fp16_words", "b_fp16_words",
    "input_fp16_words", "avg_a_fp16_per_cycle", "avg_b_fp16_per_cycle",
    "avg_input_fp16_per_cycle",
]
FINITE_FIELDS = [
    "mac_per_cycle", "spatial_utilization", "end_to_end_utilization",
    "avg_a_fp16_per_cycle", "avg_b_fp16_per_cycle",
    "avg_input_fp16_per_cycle",
]


def parse_metric(line: str) -> dict[str, str]:
    values: dict[str, str] = {}
    for token in line.strip().split()[1:]:
        if "=" not in token:
            raise ValueError(f"invalid metric token: {token!r}")
        key, value = token.split("=", 1)
        values[key] = value
    missing = [field for field in FIELDS if field not in values]
    if missing:
        raise ValueError(f"metric is missing fields: {missing}")
    return values


def read_cycles(path: Path, expected_keys: set[tuple[str, int]]) -> dict[tuple[str, int], int]:
    if not path.is_file():
        raise SystemExit(f"missing cycle reference: {path}")
    result: dict[tuple[str, int], int] = {}
    with path.open(newline="", encoding="utf-8") as handle:
        for row in csv.DictReader(handle):
            if int(row["M"]) != 1 or int(row["N"]) != 512:
                raise SystemExit(f"invalid reference workload: {row}")
            key = (row["shape"], int(row["K"]))
            if key in result:
                raise SystemExit(f"duplicate reference row: {key}")
            result[key] = int(row["cycles"])
    if set(result) != expected_keys:
        raise SystemExit(
            f"reference coverage mismatch; missing={sorted(expected_keys-set(result))}, "
            f"unexpected={sorted(set(result)-expected_keys)}"
        )
    return result


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--result-dir", type=Path, required=True)
    parser.add_argument("--pilot-reference", type=Path, required=True)
    parser.add_argument("--stage2-reference", type=Path, required=True)
    parser.add_argument("--csv", type=Path, required=True)
    parser.add_argument("--summary", type=Path, required=True)
    args = parser.parse_args()

    by_key: dict[tuple[str, int], dict[str, str]] = {}
    for shape in SHAPES:
        log_path = args.result_dir / f"tb_decode256_kformal_{shape}.log"
        if not log_path.is_file():
            raise SystemExit(f"missing formal K-sweep log: {log_path}")
        text = log_path.read_text(encoding="utf-8", errors="replace")
        if not re.search(r"^PASS: Decode256 K formal", text, re.MULTILINE):
            raise SystemExit(f"PASS marker missing: {log_path}")
        for line in text.splitlines():
            if not line.startswith("K_METRIC "):
                continue
            row = parse_metric(line)
            key = (row["shape"], int(row["K"]))
            if key in by_key:
                raise SystemExit(f"duplicate K_METRIC row: {key}")
            by_key[key] = row

    expected = {(shape, k) for shape in SHAPES for k in K_VALUES}
    if set(by_key) != expected:
        raise SystemExit(
            f"formal K-sweep coverage mismatch; missing={sorted(expected-set(by_key))}, "
            f"unexpected={sorted(set(by_key)-expected)}"
        )

    rows: list[dict[str, str]] = []
    for shape in SHAPES:
        expected_rows, expected_cols = SHAPE_DIMS[shape]
        for k in K_VALUES:
            row = by_key[(shape, k)]
            if int(row["ROWS"]) != expected_rows or int(row["COLS"]) != expected_cols:
                raise SystemExit(f"shape metadata mismatch in row {(shape, k)}")
            if expected_rows * expected_cols != 256:
                raise SystemExit(f"non-256-PE shape in row {(shape, k)}")
            if int(row["M"]) != 1 or int(row["N"]) != 512:
                raise SystemExit(f"wrong formal workload in row {(shape, k)}")
            if int(row["tile_ii"]) != max(k, expected_cols):
                raise SystemExit(f"unsafe or unexpected tile_ii in row {(shape, k)}")
            expected_tiles = 512 // expected_cols
            if int(row["col_tiles"]) != expected_tiles or int(row["tiles"]) != expected_tiles:
                raise SystemExit(f"tile-count mismatch in row {(shape, k)}")
            if int(row["useful_results"]) != 512 or int(row["emitted_results"]) != 512:
                raise SystemExit(f"result-count mismatch in row {(shape, k)}")
            if int(row["useful_macs"]) != k * 512:
                raise SystemExit(f"MAC-count mismatch in row {(shape, k)}")
            if int(row["cycles"]) <= 0:
                raise SystemExit(f"invalid cycle count in row {(shape, k)}")
            for field in FINITE_FIELDS:
                value = float(row[field])
                if not math.isfinite(value) or value < 0:
                    raise SystemExit(f"invalid {field} in row {(shape, k)}: {row[field]}")
            rows.append(row)

    pilot_keys = {(shape, k) for shape in SHAPES for k in PILOT_K_VALUES}
    pilot_reference = read_cycles(args.pilot_reference, pilot_keys)
    stage2_keys = {(shape, 256) for shape in SHAPES}
    stage2_reference = read_cycles(args.stage2_reference, stage2_keys)
    for key, expected_cycles in pilot_reference.items():
        actual_cycles = int(by_key[key]["cycles"])
        if actual_cycles != expected_cycles:
            raise SystemExit(
                f"Pilot cycle regression for {key}: formal={actual_cycles}, "
                f"pilot={expected_cycles}"
            )
    for key, expected_cycles in stage2_reference.items():
        actual_cycles = int(by_key[key]["cycles"])
        if actual_cycles != expected_cycles:
            raise SystemExit(
                f"Stage 2 K=256 cycle regression for {key}: formal={actual_cycles}, "
                f"stage2={expected_cycles}"
            )

    args.csv.parent.mkdir(parents=True, exist_ok=True)
    with args.csv.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(rows)

    md = [
        "# E11 Stage 3 Decode256 formal K Sweep summary",
        "",
        "Formal workload: `M=1`, `N=512`, "
        "`K={16,32,64,128,256,512,1024}`.",
        "",
        "The parser verified exactly 35 unique rows, five 256-PE shapes, "
        "finite/nonzero metrics, result/tile/MAC counts, and "
        "`tile_ii=max(K,COLS)`. Testbench PASS additionally requires correct "
        "FP32 values, coordinates, unique results, zero collisions, and all "
        "tile completions.",
        "",
        "| Shape | " + " | ".join(f"K={k} cycles" for k in K_VALUES) + " |",
        "| --- | " + " | ".join("---:" for _ in K_VALUES) + " |",
    ]
    for shape in SHAPES:
        md.append(
            f"| {shape} | "
            + " | ".join(by_key[(shape, k)]["cycles"] for k in K_VALUES)
            + " |"
        )
    md.extend([
        "",
        "## Regression checks",
        "",
        "- All 20 overlapping Pilot points: **exact cycle match PASS**.",
        "- All five frozen Stage 2 `K=256,N=512` points: "
        "**exact cycle match PASS**.",
        "",
    ])
    args.summary.write_text("\n".join(md), encoding="utf-8")
    print(f"PASS: wrote {len(rows)} formal K-sweep rows to {args.csv}")
    print("PASS: all 20 overlapping Pilot cycles exactly match")
    print("PASS: all five K=256 cycles exactly match frozen Stage 2")
    print(f"PASS: wrote summary to {args.summary}")


if __name__ == "__main__":
    main()
