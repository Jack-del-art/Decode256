"""Cycle/throughput model for the fixed rectangular systolic baseline.

The model intentionally separates original GEMM dimensions (M, K, N),
physical array dimensions (ROWS, COLS), and K_TILE buffering.  K tiles are
assumed to run consecutively while the PE-local accumulator remains live.
"""

from __future__ import annotations

import argparse
import csv
import math
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class BaselineConfig:
    rows: int = 128
    cols: int = 128
    k_tile: int = 128
    frequency_ghz: float = 2.0329
    pe_input_latency: int = 1
    accum_raw_latency: int = 8
    finalizer_latency: int = 9
    k_tile_gap: int = 0

    @property
    def result_tree_latency(self) -> int:
        return math.ceil(math.log2(self.rows)) if self.rows > 1 else 0

    @property
    def output_pipeline_latency(self) -> int:
        return (
            self.pe_input_latency
            + self.accum_raw_latency
            + self.result_tree_latency
            + self.finalizer_latency
        )


def chunks(total: int, width: int) -> list[int]:
    return [min(width, total - offset) for offset in range(0, total, width)]


def evaluate_gemm(m: int, k: int, n: int, cfg: BaselineConfig) -> dict[str, float | int]:
    if min(m, k, n, cfg.rows, cfg.cols, cfg.k_tile) <= 0:
        raise ValueError("all dimensions and hardware parameters must be positive")

    useful_macs = m * k * n
    mac_window_cycles_conservative = 0
    total_cycles_conservative = 0
    output_tiles = 0
    k_tiles = math.ceil(k / cfg.k_tile)
    k_gap_cycles = max(0, k_tiles - 1) * cfg.k_tile_gap
    tile_waves: list[int] = []

    # Conservative schedule: each (M tile, N tile) owns the array until its
    # complete K reduction and output pipeline have drained.
    for mt in chunks(m, cfg.rows):
        for nt in chunks(n, cfg.cols):
            wave_cycles = k + mt + nt - 2 + k_gap_cycles
            tile_waves.append(wave_cycles)
            mac_window_cycles_conservative += wave_cycles
            total_cycles_conservative += wave_cycles + cfg.output_pipeline_latency
            output_tiles += 1

    # With ping-pong boundary buffers, two output tiles may overlap spatially
    # and the next tile can launch after its K stream has been issued.  This is
    # an optimistic compute-core schedule; bandwidth can increase the II later.
    issue_interval = k + k_gap_cycles
    mac_window_cycles_pipelined = max(
        index * issue_interval + wave
        for index, wave in enumerate(tile_waves)
    )
    total_cycles_pipelined = max(
        index * issue_interval + wave + cfg.output_pipeline_latency
        for index, wave in enumerate(tile_waves)
    )

    conservative_slots = cfg.rows * cfg.cols * mac_window_cycles_conservative
    pipelined_slots = cfg.rows * cfg.cols * mac_window_cycles_pipelined
    utilization_conservative = useful_macs / conservative_slots
    utilization_pipelined = useful_macs / pipelined_slots
    seconds = total_cycles_pipelined / (cfg.frequency_ghz * 1.0e9)
    tflops = (2.0 * useful_macs / seconds) / 1.0e12

    return {
        "M": m,
        "K": k,
        "N": n,
        "array_rows": cfg.rows,
        "array_cols": cfg.cols,
        "K_t": cfg.k_tile,
        "output_tiles": output_tiles,
        "k_tiles_per_output": k_tiles,
        "issue_interval": issue_interval,
        "mac_window_cycles_conservative": mac_window_cycles_conservative,
        "mac_window_cycles_pipelined": mac_window_cycles_pipelined,
        "total_cycles_conservative": total_cycles_conservative,
        "total_cycles_pipelined": total_cycles_pipelined,
        "latency_us": seconds * 1.0e6,
        "useful_macs": useful_macs,
        "pe_utilization_conservative": utilization_conservative,
        "pe_utilization_pipelined": utilization_pipelined,
        "effective_tflops": tflops,
        "tree_latency": cfg.result_tree_latency,
        "output_pipeline_latency": cfg.output_pipeline_latency,
    }


def parse_m_values(text: str) -> list[int]:
    return [int(item.strip()) for item in text.split(",") if item.strip()]


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--m-values", default="1,2,4,8,16,32,64,128,256,512")
    parser.add_argument("--k", type=int, default=4096)
    parser.add_argument("--n", type=int, default=4096)
    parser.add_argument("--rows", type=int, default=128)
    parser.add_argument("--cols", type=int, default=128)
    parser.add_argument("--k-tile", type=int, default=128)
    parser.add_argument("--frequency-ghz", type=float, default=2.0329)
    parser.add_argument("--k-tile-gap", type=int, default=0)
    parser.add_argument("--csv", type=Path, default=Path("baseline_cycles.csv"))
    args = parser.parse_args()

    cfg = BaselineConfig(
        rows=args.rows,
        cols=args.cols,
        k_tile=args.k_tile,
        frequency_ghz=args.frequency_ghz,
        k_tile_gap=args.k_tile_gap,
    )
    rows = [evaluate_gemm(m, args.k, args.n, cfg) for m in parse_m_values(args.m_values)]

    with args.csv.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)

    print(f"wrote {len(rows)} rows to {args.csv}")
    for row in rows:
        print(
            f"M={row['M']:4d} cycles={row['total_cycles_pipelined']:9d} "
            f"util={100.0 * row['pe_utilization_pipelined']:7.3f}% "
            f"throughput={row['effective_tflops']:8.3f} TFLOP/s"
        )


if __name__ == "__main__":
    main()
