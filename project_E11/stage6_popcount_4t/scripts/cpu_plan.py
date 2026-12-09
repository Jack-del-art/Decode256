#!/usr/bin/env python3
import argparse
from collections import Counter, defaultdict
import os
from pathlib import Path
import re
import subprocess
import sys
import time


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


def cpu_ticks():
    ticks = {}
    for line in Path("/proc/stat").read_text().splitlines():
        fields = line.split()
        if not fields or not re.fullmatch(r"cpu[0-9]*", fields[0]):
            continue
        values = [int(v) for v in fields[1:9]]
        ticks[fields[0]] = (sum(values), values[3] + values[4], values[4])
    return ticks


def sample_cpu():
    first = cpu_ticks()
    time.sleep(1)
    busy = {}
    for label, (total, idle, wait) in cpu_ticks().items():
        if label not in first:
            continue
        total -= first[label][0]
        idle -= first[label][1]
        wait -= first[label][2]
        if total <= 0:
            continue
        load = min(100.0, max(0.0, 100.0 * (total - idle) / total))
        if label == "cpu":
            print(f"CPU_SAMPLE_BUSY_PCT={load:.1f} CPU_SAMPLE_IOWAIT_PCT={100.0 * max(0, wait) / total:.1f}")
        else:
            busy[int(label[3:])] = load
    return busy


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", metavar="CPU_LIST")
    parser.add_argument("--allow-unpinned-overlap", action="store_true")
    args = parser.parse_args()
    threads = 4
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
    loads = sample_cpu() if not args.check else {}
    pattern = re.compile(r"ooogemm|fpu|openroad|yosys|canonicalize|stage6|klayout|taskset", re.I)
    reserved = set()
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
            reserved.update(narrow)
            print(f"JOB PID={proc.name} MASK={','.join(map(str, sorted(base_mask)))} "
                  f"THREAD_PINNED={','.join(map(str, sorted(narrow))) or '-'} "
                  f"UNPINNED={int(has_broad_thread)} "
                  f"CMD={command[:240]}", file=sys.stderr)
        except (ValueError, OSError):
            continue

    excluded = core_keys(reserved)
    options = defaultdict(list)
    core_load = defaultdict(float)
    preferred = {}
    for cpu, location in topology.items():
        core_load[location[:2]] += loads.get(cpu, 100.0)
    for cpu in sorted(allowed & topology.keys()):
        socket, core, node = topology[cpu]
        key = socket, core
        if key not in excluded and (key not in preferred or
                loads.get(cpu, 100.0) < loads.get(preferred[key], 100.0)):
            preferred[key] = cpu
    for cpu in preferred.values():
        socket, _, node = topology[cpu]
        options[node, socket].append(cpu)
    if broad:
        print("WARNING: At least one compute process can move across this session's CPUs.", file=sys.stderr)
    if args.check:
        try:
            cpus = cpu_set(args.check)
        except ValueError as exc:
            parser.error(str(exc))
        if (len(cpus) != threads or not cpus <= (allowed & topology.keys())
                or len(core_keys(cpus)) != threads
                or core_keys(cpus) & excluded):
            parser.error("Need four allowed CPUs on distinct physical cores outside other jobs' pinned cores.")
        if broad and not args.allow_unpinned_overlap:
            parser.error("Detected broad-affinity jobs. Shared mode requires lab approval.")
    else:
        def load_key(cpu):
            return core_load[topology[cpu][:2]], cpu

        candidates = []
        for location, cpu_list in options.items():
            ranked = sorted(cpu_list, key=load_key)
            print(f"NODE={location[0]} SOCKET={location[1]} UNRESERVED_PHYSICAL_CORES={len(ranked)}")
            if len(ranked) >= threads:
                group = ranked[:threads]
                candidates.append((sum(load_key(cpu)[0] for cpu in group), location, group))
        if candidates:
            cpus = set(min(candidates)[2])
        elif len(preferred) >= threads:
            cpus = set(sorted(preferred.values(), key=load_key)[:threads])
            print("WARNING: 4 unreserved cores require multiple NUMA nodes or sockets.", file=sys.stderr)
        else:
            parser.error("Fewer than four physical cores are outside existing jobs' pinned masks and SMT siblings.")
    print("CPU_LIST=" + ",".join(map(str, sorted(cpus))))
    print("NUMA_NODES=" + ",".join(map(str, sorted({topology[cpu][2] for cpu in cpus}))))
    print(f"CPU_THREADS={threads}")
    if loads:
        print("SELECTED_LOGICAL_BUSY_PCT=" + ",".join(f"{cpu}:{loads.get(cpu, 100.0):.1f}" for cpu in sorted(cpus)))
    print(f"STRICT_DISJOINT={'no' if broad else 'yes'}")


if __name__ == "__main__":
    main()
