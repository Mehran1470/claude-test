#!/usr/bin/env python3
"""Reads ci/out after a run and reports WHICH process/file/stack called a UID-changing syscall with
argument 0 (setuid/setreuid/setresuid/setfsuid), and whether it descends from a uid-1000 process.
Observe-only analysis of the kernel trace; nothing here changes UIDs."""
import re, sys, os, collections
out = sys.argv[1] if len(sys.argv) > 1 else "ci/out"
def rd(n):
    try:
        return open(os.path.join(out, n), errors="replace").read().splitlines()
    except Exception:
        return []
ps = {}
for fn in ("ps-before-install.txt", "ps-after-install.txt"):
    for l in rd(fn)[1:]:
        p = l.split(None, 4)
        if len(p) == 5 and p[0].isdigit() and p[1].isdigit():
            ps.setdefault(int(p[0]), (int(p[1]), p[2], p[4]))
ev = re.compile(r"^\s*(.+)-(\d+)\s+\[\d+\]\s+\S+\s+([\d.]+):\s+(\w+):\s*(.*)$")
NAMES = {105: "setuid", 113: "setreuid", 117: "setresuid", 122: "setfsuid", 126: "capset"}
parent, execs, calls = {}, collections.defaultdict(list), []
cur = None
for l in rd("trace.log"):
    m = ev.match(l)
    if not m:
        if cur is not None and "=>" in l and len(cur["stack"]) < 8:
            cur["stack"].append(l.strip())
        continue
    cur = None
    comm, pid, ts, name, rest = m.group(1), int(m.group(2)), float(m.group(3)), m.group(4), m.group(5)
    if name == "sched_process_fork":
        mm = re.search(r"\bpid=(\d+) child_comm=.*child_pid=(\d+)", rest)
        if mm:
            parent[int(mm.group(2))] = int(mm.group(1))
    elif name == "sched_process_exec":
        mm = re.search(r"filename=(\S+)", rest)
        if mm:
            execs[pid].append((ts, mm.group(1)))
    elif name == "sys_enter":
        mm = re.match(r"NR (\d+) \(([0-9a-fA-F]+)", rest)
        if mm and int(mm.group(1)) in NAMES:
            cur = {"comm": comm, "pid": pid, "ts": ts, "nr": int(mm.group(1)), "a0": mm.group(2), "stack": []}
            calls.append(cur)
def chain(pid):
    res, seen = [], set()
    while pid and pid not in seen and len(res) < 8:
        seen.add(pid)
        info = ps.get(pid)
        res.append((pid, info[1] if info else "?", info[2] if info else "?"))
        pid = parent.get(pid) or (info[0] if info else 0)
    return res
zero = [c for c in calls if c["nr"] != 126 and c["a0"].lstrip("0") == ""]
flagged = []
for c in zero:
    c["chain"] = chain(c["pid"])
    c["from1000"] = any(u == "1000" for _, u, _ in c["chain"])
    flagged.append(c)
flagged.sort(key=lambda c: (not c["from1000"], c["ts"]))
n1000 = sum(1 for c in flagged if c["from1000"])
defex_lines = sum(1 for f in ("logcat.log", "dmesg.log", "dmesg-final.log") for l in rd(f) if "defex" in l.lower())
print("UID_REPORT: %d UID-syscall events traced, %d with first arg 0 (->root), %d of those descend from a uid-1000 process, %d 'defex' lines in logs (stock emulator has no DEFEX)"
      % (len(calls), len(zero), n1000, defex_lines))
print("ps snapshots known processes: %d; fork events: %d" % (len(ps), len(parent)))
for c in flagged[:60]:
    ex = [f for t, f in execs.get(c["pid"], []) if t <= c["ts"]]
    print("\n== t=%.6f %s(%s...) by %s pid=%d  FROM_UID_1000=%s" % (c["ts"], NAMES[c["nr"]], c["a0"], c["comm"], c["pid"], c["from1000"]))
    print("   exec file: %s" % (ex[-1] if ex else "(no exec seen: forked/zygote-style process)"))
    print("   ancestry : " + " <- ".join("%s(pid=%d,uid=%s)" % (n, p, u) for p, u, n in c["chain"]))
    for s in c["stack"]:
        print("   stack    : " + s)
