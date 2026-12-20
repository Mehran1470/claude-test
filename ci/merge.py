#!/usr/bin/env python3
"""Merge every log source into ONE chronological file: MASTER-TIMELINE.log

Sources: run.sh steps, logcat (all buffers), kernel log (dmesg), kernel trace
(exec / setuid / signals / mounts / incfs), and the per-second UID watcher.
Sections, in order: TEST_RESULTS (which test really ran / failed),
ADB_PERMISSION_AUDIT (real adb root result, shell/system/app UIDs, per-resource
access), KEY EVENTS (suspicious moments), then the full timeline.
"""
import re, sys, os, datetime

OUT = sys.argv[1] if len(sys.argv) > 1 else "ci/out"


def rd(name):
    p = os.path.join(OUT, name)
    if not os.path.exists(p):
        return []
    with open(p, errors="replace") as f:
        return f.read().splitlines()


events = []  # (epoch, source, text)
host0 = dev0 = None
sync = rd("sync.txt")
if sync:
    a = sync[0].split()
    host0, dev0 = float(a[0]), float(a[1])


def dev2epoch(t):
    return None if host0 is None else host0 + (t - dev0)


for l in rd("timeline.log"):
    m = re.match(r"^(\d+\.\d+) \[RUNSH\] (.*)", l)
    if m:
        events.append((float(m.group(1)), "RUNSH", m.group(2)))

rx = re.compile(r"^(\d{4})-(\d\d)-(\d\d) (\d\d):(\d\d):(\d\d)\.(\d{3}) (.*)")
for l in rd("logcat.log"):
    m = rx.match(l)
    if m:
        y, mo, d, h, mi, s, ms, rest = m.groups()
        dt = datetime.datetime(int(y), int(mo), int(d), int(h), int(mi), int(s),
                               tzinfo=datetime.timezone.utc)
        events.append((dt.timestamp() + int(ms) / 1000.0, "LOGCAT", rest))

for l in rd("dmesg.log"):
    m = re.match(r"^\[\s*(\d+\.\d+)\]\s*(.*)", l)
    if m:
        t = dev2epoch(float(m.group(1)))
        if t is not None:
            events.append((t, "KERNEL", m.group(2)))

rt = re.compile(r"^\s*(.+?)-(\d+)\s+\[\d+\]\s+\S+\s+(\d+\.\d+):\s+(.*)")
for l in rd("trace.log"):
    m = rt.match(l)
    if m:
        t = dev2epoch(float(m.group(3)))
        if t is not None:
            events.append((t, "TRACE", "%s(pid %s) %s" % (m.group(1), m.group(2), m.group(4))))

cur = None
for l in rd("uid-watch.log"):
    if l.startswith("== "):
        try:
            cur = float(l[3:].strip())
        except ValueError:
            cur = None
    elif cur is not None and l.strip():
        events.append((cur, "UIDWATCH", l.strip()))

events.sort(key=lambda e: e[0])


def fmt(t):
    return datetime.datetime.fromtimestamp(t, datetime.timezone.utc).strftime(
        "%Y-%m-%d %H:%M:%S.%f")[:-3]


KEY_TEXT = re.compile(
    r"defex|FATAL EXCEPTION|Fatal signal|[Kk]ernel panic|Oops|BUG:|WATCHDOG|"
    r"system_server.*(died|killed)|Process system_server|tombstone|"
    r"incfs.*(error|fail)|Incremental.*(error|fail|crash)", re.I)
PROC = re.compile(r"system_server|installd|incfs|incremental|vold|Binder", re.I)
ZERO_ID = re.compile(r"(uid|euid|ruid|suid|fsuid)\w*:\s*(0x0+|0)\b")
# ADB audit lines that mean "access was NOT fully available" -> surface in KEY EVENTS
ADB_LIMIT = re.compile(
    r"\[(DENIED|FAILED|TIMEOUT|PARTIAL|EMPTY|MISSING|ERROR-TEXT)|NOT_GRANTED|ROOT_STATE=UNKNOWN|LIMITATION|NOT EXECUTED")
# test results that are not a clean PASS -> surface in KEY EVENTS
TEST_BAD = re.compile(r"^TEST_RESULT \[(FAIL|INFRA_FAIL|NOT_RUN)\]")

key = []
for t, s, x in events:
    why = None
    if s == "UIDWATCH" and "system_server" in x:
        f = x.split()
        if len(f) >= 2 and f[1] not in ("1000",):
            why = "system_server UID is not 1000"
    elif s == "TRACE":
        if "sys_enter_set" in x and PROC.search(x) and ZERO_ID.search(x):
            why = "set*uid to 0 by a system process"
        elif "signal_generate" in x and "sig=9" in x:
            why = "SIGKILL sent"
    elif s in ("LOGCAT", "KERNEL", "RUNSH"):
        if s == "RUNSH" and x.startswith("ADB_AUDIT") and ADB_LIMIT.search(x):
            why = "ADB access limitation"
        elif s == "RUNSH" and TEST_BAD.match(x):
            why = "test did not pass"
        elif KEY_TEXT.search(x) or (s == "RUNSH" and re.search(
                r"NOT RESPONDING|DIED|START|END", x)):
            why = "key message"
    if why:
        key.append("%s [%s] (%s) %s" % (fmt(t), s, why, x))

MAX_LINES = 200000
body = ["%s [%s] %s" % (fmt(t), s, x) for t, s, x in events]
truncated = len(body) > MAX_LINES
if truncated:
    body = body[-MAX_LINES:]

audit = rd("adb-permission-audit.txt")
results = rd("test-results.txt")

with open(os.path.join(OUT, "MASTER-TIMELINE.log"), "w") as f:
    f.write("MASTER TIMELINE (UTC). Sources: RUNSH, LOGCAT, KERNEL, TRACE, UIDWATCH, ADB_PERMISSION_AUDIT, TEST_RESULTS\n")
    f.write("TRACE lines show which program was executed (sched_process_exec), UID changes\n")
    f.write("(sys_enter_set*uid), signals (signal_generate) and mounts, per process name/pid.\n")
    f.write("Total events: %d%s\n\n" % (len(events), " (showing last %d)" % MAX_LINES if truncated else ""))

    f.write("===== TEST_RESULTS =====\n")
    f.write("PASS = ran and passed | FAIL = ran and failed | INFRA_FAIL = environment broke, test could not run\n")
    f.write("NOT_RUN = skipped because a required earlier step failed | INFO = informational, not pass/fail\n")
    if results:
        for l in results:
            p = l.split("\t")
            while len(p) < 3:
                p.append("")
            f.write("  [%-10s] %s - %s\n" % (p[1], p[0], p[2]))
    else:
        f.write("(no test-results.txt: run.sh did not reach the test bookkeeping)\n")
    f.write("===== END OF TEST_RESULTS =====\n\n")

    f.write("===== ADB_PERMISSION_AUDIT =====\n")
    f.write("Real access state, read-only checks. No UID, permission, capability or SELinux\n")
    f.write("setting was changed. Shell UID (2000), system process UIDs (e.g. system_server\n")
    f.write("1000) and app UIDs (10000+) are reported separately and unmodified.\n")
    if audit:
        f.write("\n".join(audit[:800]) + "\n")
        if len(audit) > 800:
            f.write("... (%d more audit lines in adb-permission-audit.txt)\n" % (len(audit) - 800))
    else:
        f.write("(no audit data: adb-permission-audit.txt is missing or empty - run.sh did not reach the audit)\n")
    f.write("===== END OF ADB_PERMISSION_AUDIT =====\n\n")

    f.write("===== KEY EVENTS (%d) =====\n" % len(key))
    f.write("\n".join(key[:400]) + "\n\n")
    f.write("===== FULL TIMELINE =====\n")
    f.write("\n".join(body) + "\n")

print("events=%d key=%d truncated=%s audit_lines=%d results=%d" % (
    len(events), len(key), truncated, len(audit), len(results)))
