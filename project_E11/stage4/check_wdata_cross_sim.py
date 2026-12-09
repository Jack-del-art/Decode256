"""Compare completed Verilator WDATA runs with their XSim counterparts."""

import argparse
from pathlib import Path


def read_log(path, shape, formal):
    prefix = "WDATA_FORMAL " if formal else "WDATA_METRIC "
    limits = {0, 32, 40, 64, 128, 256} if formal else {0, 32, 256}
    kind = " formal" if formal else ""
    marker = f"PASS: Stage 4 WDATA{kind} shape={shape} cases={len(limits)}"
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    if lines.count(marker) != 1 or any(
        line.startswith(("Fatal:", "ERROR:", "%Error")) for line in lines
    ):
        raise ValueError(f"incomplete or failed simulation: {path}")
    cols = int(shape.split("x")[1])
    cases = {}
    for line in lines:
        if not line.startswith(prefix):
            continue
        fields = dict(token.split("=", 1) for token in line.split()[1:])
        limit = int(fields["limit"])
        peak = int(fields["external_peak" if formal else "peak"])
        if (
            fields["shape"] != shape or limit in cases
            or int(fields["results"]) != 512
            or int(fields["words"]) != (512 + 512 // cols) * 256
            or int(fields["cycles"]) != int(fields["dut_cycles"]) + int(fields["waits"])
            or (limit and peak > limit)
            or (not limit and (int(fields["waits"]) != 0 or peak != cols + 1))
        ):
            raise ValueError(f"invalid result: {path}: {line}")
        cases[limit] = fields
    if set(cases) != limits:
        raise ValueError(f"case coverage mismatch: {path}: {sorted(cases)}")
    return cases


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("pilot", "formal"))
    parser.add_argument("verilator_logs", type=Path)
    parser.add_argument("xsim_logs", type=Path)
    args = parser.parse_args()
    formal = args.mode == "formal"
    names = {"1x256": "wide", "16x16": "square"}
    shapes = ("1x256", "2x128", "4x64", "8x32", "16x16") if formal else tuple(names)
    count = 0
    for shape in shapes:
        actual = read_log(args.verilator_logs / f"sim_{shape}.log", shape, formal)
        reference_name = f"sim_{shape}.log" if formal else f"wdata_{names[shape]}.log"
        reference = read_log(args.xsim_logs / reference_name, shape, formal)
        for limit, fields in actual.items():
            if fields != reference[limit]:
                keys = sorted(fields.keys() | reference[limit].keys())
                differences = ", ".join(
                    f"{key}={fields.get(key)} (XSim {reference[limit].get(key)})"
                    for key in keys if fields.get(key) != reference[limit].get(key)
                )
                raise ValueError(f"{shape}, WDATA={limit or 'unlimited'}: {differences}")
            count += 1
            print(f"PASS {shape}, WDATA={limit or 'unlimited'}, cycles={fields['cycles']}, "
                  f"stall_cycles={fields['waits']}, FP32 scoreboard=512/512")
    print(f"PASS: {count} exact {args.mode} cross-simulator rows")


if __name__ == "__main__":
    main()
