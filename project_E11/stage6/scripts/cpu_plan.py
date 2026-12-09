#!/usr/bin/env python3
import argparse
from collections import Counter, defaultdict
import os
from pathlib import Path
import re
import subprocess
import sys


def cpu_set(text):
    cpus = set()
    for part in text.strip().split(","):
        first, separator, last = part.partition("-")
        begin, end = int(first), int(last if separator else first)
        if begin > end:
            raise ValueError(f"Invalid CPU range: {part}")
        cpus.update(range(begin, end + 1))
    return cpus


def affinity(status):
    for line in status.read_text().splitlines():
        if line.startswith("Cpus_allowed_list:"):
            return cpu_set(line.split(":", 1)[1])
    return set()


def last_cpu(stat):
    return int(stat.read_text().rsplit(")", 1)[1].split()[36])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", metavar="CPU_LIST")
    parser.add_argument("--allow-unpinned-overlap", action="store_true")
    args = parser.parse_args()
    allowed = os.sched_getaffinity(0)
    topology = {}
    lines = subprocess.check_output(["lscpu", "-p=CPU,CORE,SOCKET,NODE"], text=True)
    for line in lines.splitlines():
        if not line or line.startswith("#"):
            continue
        cpu, core, socket, node = line.split(",")
        topology[int(cpu)] = (int(socket), int(core), int(node) if node else -1)
    print(f"ONLINE_CPUS={len(topology)} ALLOWED_CPUS={len(allowed)}", file=sys.stderr)
    for node, count in sorted(Counter(x[2] for x in topology.values()).items()):
        cores = {(socket, core) for socket, core, n in topology.values() if n == node}
        print(f"NUMA_NODE={node} LOGICAL_CPUS={count} PHYSICAL_CORES={len(cores)}", file=sys.stderr)

    def core_keys(cpus):
        return {topology[cpu][:2] for cpu in cpus if cpu in topology}

    eligible_cores = core_keys(allowed)
    pattern = re.compile(r"ooogemm|fpu|openroad|yosys|canonicalize|stage6|klayout|taskset", re.I)
    reserved, broad_active = set(), set()
    broad = False
    for proc in Path("/proc").iterdir():
        if not proc.name.isdecimal() or int(proc.name) in {os.getpid(), os.getppid()}:
            continue
        try:
            command = (proc / "cmdline").read_bytes().decode(errors="replace").replace("\0", " ")
            if not command.strip():
                continue
            try:
                cwd = os.readlink(proc / "cwd")
            except OSError:
                cwd = ""
            if not pattern.search(command) and not re.search(r"ooogemm|/fpu", cwd, re.I):
                continue
            base_mask = affinity(proc / "status")
            narrow = set()
            has_broad_thread = bool(base_mask and allowed <= base_mask)
            for task in (proc / "task").iterdir():
                try:
                    mask = affinity(task / "status")
                    if allowed <= mask:
                        has_broad_thread = True
                        broad_active.add(last_cpu(task / "stat"))
                    else:
                        narrow.update(mask)
                except (ValueError, OSError):
                    continue
            if not allowed <= base_mask:
                narrow.update(base_mask)
            if not has_broad_thread and not (core_keys(narrow) & eligible_cores):
                continue
            if has_broad_thread:
                broad = True
                try:
                    broad_active.add(last_cpu(proc / "stat"))
                except (ValueError, OSError):
                    pass
            reserved.update(narrow)
            print(f"JOB PID={proc.name} MASK={','.join(map(str, sorted(base_mask)))} "
                  f"THREAD_PINNED={','.join(map(str, sorted(narrow))) or '-'} "
                  f"UNPINNED={int(has_broad_thread)} "
                  f"CMD={command[:240]}", file=sys.stderr)
        except (ValueError, OSError):
            continue

    excluded = core_keys(reserved)
    active = core_keys(broad_active)
    options = defaultdict(list)
    seen = set()
    for cpu in sorted(allowed & topology.keys()):
        socket, core, node = topology[cpu]
        key = socket, core
        if key not in excluded and key not in seen:
            options[node, socket].append(cpu)
            seen.add(key)
    if broad:
        print("WARNING: At least one compute process can move across this session's CPUs.", file=sys.stderr)
    if args.check:
        try:
            cpus = cpu_set(args.check)
        except ValueError as exc:
            parser.error(str(exc))
        if (len(cpus) != 8 or not cpus <= (allowed & topology.keys())
                or len(core_keys(cpus)) != 8
                or len({(topology[cpu][0], topology[cpu][2]) for cpu in cpus}) != 1
                or core_keys(cpus) & excluded):
            parser.error("Need eight allowed CPUs on separate, unreserved cores of one NUMA node/socket.")
        if broad and not args.allow_unpinned_overlap:
            parser.error("Review broad-affinity jobs before using --allow-unpinned-overlap.")
    else:
        candidates = []
        for location, cpu_list in options.items():
            ranked = sorted(cpu_list, key=lambda cpu: (topology[cpu][:2] in active, cpu))
            if len(ranked) >= 8:
                candidates.append((len(core_keys(ranked[:8]) & active), -len(ranked), location, ranked[:8]))
        if not candidates:
            parser.error("No NUMA node/socket has eight unreserved physical cores.")
        cpus = set(min(candidates)[3])
    print("CPU_LIST=" + ",".join(map(str, sorted(cpus))))
    print(f"NUMA_NODE={topology[min(cpus)][2]}")
    print(f"STRICT_DISJOINT={'no' if broad else 'yes'}")


if __name__ == "__main__":
    main()
