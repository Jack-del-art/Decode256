#!/usr/bin/env python3
"""Check the five-shape E11 Stage 3 K-pilot logs and write frozen-ready outputs."""

from __future__ import annotations

import argparse
import csv
import math
import re
from pathlib import Path


SHAPES = ["1x256", "2x128", "4x64", "8x32", "16x16"]
K_VALUES = [64, 128, 256, 512]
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


def read_reference(path: Path) -> dict[str, int]:
    if not path.is_file():
        raise SystemExit(f"missing frozen Stage 2 reference: {path}")
    reference: dict[str, int] = {}
    with path.open(newline="", encoding="utf-8") as handle:
        for row in csv.DictReader(handle):
            if int(row["M"]) != 1 or int(row["K"]) != 256 or int(row["N"]) != 512:
                raise SystemExit(f"invalid Stage 2 reference row: {row}")
            reference[row["shape"]] = int(row["cycles"])
    if set(reference) != set(SHAPES):
        raise SystemExit("Stage 2 reference does not contain exactly the five shapes")
    return reference


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--result-dir", type=Path, required=True)
    parser.add_argument("--reference", type=Path, required=True)
    parser.add_argument("--csv", type=Path, required=True)
    parser.add_argument("--summary", type=Path, required=True)
    args = parser.parse_args()

    by_key: dict[tuple[str, int], dict[str, str]] = {}
    for shape in SHAPES:
        log_path = args.result_dir / f"tb_decode256_ksweep_{shape}.log"
        if not log_path.is_file():
            raise SystemExit(f"missing K-pilot log: {log_path}")
        text = log_path.read_text(encoding="utf-8", errors="replace")
        if not re.search(r"^PASS: Decode256 K pilot", text, re.MULTILINE):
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
    actual = set(by_key)
    if actual != expected:
        raise SystemExit(
            f"K-pilot coverage mismatch; missing={sorted(expected-actual)}, "
            f"unexpected={sorted(actual-expected)}"
        )

    rows: list[dict[str, str]] = []
    for shape in SHAPES:
        for k in K_VALUES:
            row = by_key[(shape, k)]
            cols = int(row["COLS"])
            if int(row["M"]) != 1 or int(row["N"]) != 512:
                raise SystemExit(f"wrong pilot workload in row {(shape, k)}")
            if int(row["tile_ii"]) != max(k, cols):
                raise SystemExit(f"unsafe or unexpected tile_ii in row {(shape, k)}")
            if int(row["useful_results"]) != 512 or int(row["emitted_results"]) != 512:
                raise SystemExit(f"result-count mismatch in row {(shape, k)}")
            if int(row["cycles"]) <= 0:
                raise SystemExit(f"invalid cycle count in row {(shape, k)}")
            for field in FINITE_FIELDS:
                value = float(row[field])
                if not math.isfinite(value) or value < 0:
                    raise SystemExit(f"invalid {field} in row {(shape, k)}: {row[field]}")
            rows.append(row)

    reference = read_reference(args.reference)
    regressions: list[str] = []
    for shape in SHAPES:
        actual_cycles = int(by_key[(shape, 256)]["cycles"])
        expected_cycles = reference[shape]
        if actual_cycles != expected_cycles:
            raise SystemExit(
                f"K=256 cycle regression for {shape}: "
                f"pilot={actual_cycles}, frozen_stage2={expected_cycles}"
            )
        regressions.append(f"{shape}: {actual_cycles}")

    args.csv.parent.mkdir(parents=True, exist_ok=True)
    with args.csv.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(rows)

    md = [
        "# E11 Stage 3 Decode256 K Pilot summary",
        "",
        "Pilot workload: `M=1`, `N=512`, `K={64,128,256,512}`.",
        "",
        "The parser verified 20 unique rows, finite/nonzero metrics, "
        "`useful_results=emitted_results=512`, and `tile_ii=max(K,COLS)`. "
        "The testbench PASS marker additionally requires correct FP32 values, "
        "coordinates, unique results, zero collisions, and all tile completions.",
        "",
        "| Shape | K=64 cycles | K=128 cycles | K=256 cycles | K=512 cycles |",
        "| --- | ---: | ---: | ---: | ---: |",
    ]
    for shape in SHAPES:
        cycles = [by_key[(shape, k)]["cycles"] for k in K_VALUES]
        md.append(f"| {shape} | " + " | ".join(cycles) + " |")
    md.extend([
        "",
        "## Frozen Stage 2 K=256,N=512 cycle check",
        "",
        "Exact match: **PASS** for all five shapes.",
        "",
        "| Shape | Stage 3 pilot | Frozen Stage 2 | Delta |",
        "| --- | ---: | ---: | ---: |",
    ])
    for shape in SHAPES:
        cycles = int(by_key[(shape, 256)]["cycles"])
        md.append(f"| {shape} | {cycles} | {reference[shape]} | 0 |")
    md.append("")
    args.summary.write_text("\n".join(md), encoding="utf-8")

    print(f"PASS: wrote {len(rows)} K-pilot rows to {args.csv}")
    print("PASS: K=256 cycles exactly match frozen Stage 2: " + ", ".join(regressions))
    print(f"PASS: wrote summary to {args.summary}")


if __name__ == "__main__":
    main()
