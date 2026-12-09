#!/usr/bin/env python3
"""Convert the five formal E11 N-sweep logs into a checked CSV and summary."""

from __future__ import annotations

import argparse
import csv
import math
import re
from pathlib import Path


SHAPES = ["1x256", "2x128", "4x64", "8x32", "16x16"]
N_VALUES = [16, 32, 64, 128, 256, 512, 1024]
FIELDS = [
    "shape", "ROWS", "COLS", "M", "K", "N", "col_tiles", "tiles",
    "cycles", "useful_results", "emitted_results", "pe_slots",
    "useful_macs", "mac_per_cycle", "spatial_utilization",
    "end_to_end_utilization", "spatial_utilization_ppm",
    "end_to_end_utilization_ppm", "a_fp16_words", "b_fp16_words",
    "input_fp16_words", "avg_a_fp16_per_cycle", "avg_b_fp16_per_cycle",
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


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--result-dir", type=Path, required=True)
    parser.add_argument("--csv", type=Path, required=True)
    parser.add_argument("--summary", type=Path, required=True)
    args = parser.parse_args()

    rows: list[dict[str, str]] = []
    by_key: dict[tuple[str, int], dict[str, str]] = {}
    for shape in SHAPES:
        log_path = args.result_dir / f"tb_decode256_nsweep_{shape}.log"
        if not log_path.is_file():
            raise SystemExit(f"missing formal N-sweep log: {log_path}")
        text = log_path.read_text(encoding="utf-8", errors="replace")
        if not re.search(r"^PASS: Decode256 N sweep", text, re.MULTILINE):
            raise SystemExit(f"PASS marker missing: {log_path}")
        for line in text.splitlines():
            if not line.startswith("N_METRIC "):
                continue
            row = parse_metric(line)
            key = (row["shape"], int(row["N"]))
            if key in by_key:
                raise SystemExit(f"duplicate N_METRIC row: {key}")
            by_key[key] = row

    expected = {(shape, n) for shape in SHAPES for n in N_VALUES}
    actual = set(by_key)
    if actual != expected:
        raise SystemExit(
            f"formal N-sweep coverage mismatch; missing={sorted(expected-actual)}, "
            f"unexpected={sorted(actual-expected)}"
        )

    for shape in SHAPES:
        for n in N_VALUES:
            row = by_key[(shape, n)]
            if int(row["M"]) != 1 or int(row["K"]) != 256:
                raise SystemExit(f"wrong formal workload in row {(shape, n)}")
            if int(row["useful_results"]) != n or int(row["emitted_results"]) != n:
                raise SystemExit(f"result-count mismatch in row {(shape, n)}")
            if int(row["cycles"]) <= 0:
                raise SystemExit(f"invalid cycle count in row {(shape, n)}: {row['cycles']}")
            for field in (
                "mac_per_cycle",
                "spatial_utilization",
                "end_to_end_utilization",
                "avg_a_fp16_per_cycle",
                "avg_b_fp16_per_cycle",
                "avg_input_fp16_per_cycle",
            ):
                value = float(row[field])
                if not math.isfinite(value) or value < 0:
                    raise SystemExit(
                        f"invalid {field} in row {(shape, n)}: {row[field]}"
                    )
            rows.append(row)

    args.csv.parent.mkdir(parents=True, exist_ok=True)
    with args.csv.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(rows)

    md = [
        "# E11 Decode256 N Sweep summary",
        "",
        "Formal workload: `M=1`, `K=256`, "
        "`N={16,32,64,128,256,512,1024}`.",
        "",
        "All rows below come from logs containing the required PASS marker; "
        "the parser also verified exactly 35 unique metric rows and "
        "`useful_results=emitted_results=N`.",
        "",
        "| Shape | " + " | ".join(f"N={n} cycles" for n in N_VALUES) + " |",
        "| --- | " + " | ".join("---:" for _ in N_VALUES) + " |",
    ]
    for shape in SHAPES:
        cycles = [by_key[(shape, n)]["cycles"] for n in N_VALUES]
        md.append("| " + shape + " | " + " | ".join(cycles) + " |")

    md.extend([
        "",
        "| Shape | N=1024 MAC/cycle | N=1024 end-to-end utilization | "
        "N=1024 input FP16 words/cycle |",
        "| --- | ---: | ---: | ---: |",
    ])
    for shape in SHAPES:
        row = by_key[(shape, 1024)]
        md.append(
            f"| {shape} | {row['mac_per_cycle']} | "
            f"{row['end_to_end_utilization']} | "
            f"{row['avg_input_fp16_per_cycle']} |"
        )
    md.append("")
    args.summary.write_text("\n".join(md), encoding="utf-8")
    print(f"PASS: wrote {len(rows)} N-sweep rows to {args.csv}")
    print(f"PASS: wrote summary to {args.summary}")


if __name__ == "__main__":
    main()

