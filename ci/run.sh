#!/usr/bin/env bash
# Boots an Android emulator (with its own kernel) on the GitHub runner,
# runs an incremental install, and records everything with timestamps.
# At the end ci/merge.py merges all sources into ONE file: MASTER-TIMELINE.log
# Safety: a watchdog stops everything after 25 minutes and partial logs are
# copied to /tmp/out after every step, so a report is ALWAYS saved.
#
# EXIT CODE (the workflow must NOT swallow it):
#   0 = every test that was defined really ran and passed
#   1 = at least one test ran and FAILED
#   2 = environment/emulator failure: tests could not run (INFRA_FAIL / NOT_RUN)
#   3 = interrupted (25-minute watchdog or cancel)
# Every test is listed in ci/out/test-results.txt and in the TEST_RESULTS
# section of MASTER-TIMELINE.log with its real status.
set +e
OUT=ci/out
mkdir -p "$OUT" /tmp/out
TL="$OUT/timeline.log"
AUDIT="$OUT/adb-permission-audit.txt"   # becomes the ADB_PERMISSION_AUDIT section of MASTER-TIMELINE.log
RESULTS="$OUT/test-results.txt"         # becomes the TEST_RESULTS section of MASTER-TIMELINE.log
: > "$AUDIT"
: > "$RESULTS"
ROOT_STATE="UNKNOWN"
INFRA_FAILS=0; TEST_FAILS=0; TESTS_RUN=0; INTERRUPTED=0; EXIT_CODE=0
sync_out() { cp -r "$OUT"/. /tmp/out/ 2>/dev/null; }
log() { echo "$(date -u +%s.%3N) [RUNSH] $*" | tee -a "$TL"; sync_out; }

# ---------------------------------------------------------------------------
# Test result bookkeeping. Statuses:
#   PASS        test ran and passed
#   FAIL        test ran and failed
#   INFRA_FAIL  environment broke, so the test could NOT run / be trusted
#   NOT_RUN     skipped because an earlier required step failed (reason given)
#   INFO        informational step (not a pass/fail test)
# ---------------------------------------------------------------------------
result() { # NAME STATUS DETAIL
  printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$RESULTS"
  case "$2" in
    INFRA_FAIL) INFRA_FAILS=$((INFRA_FAILS+1)) ;;
    FAIL)       TEST_FAILS=$((TEST_FAILS+1)) ;;
  esac
  case "$1:$2" in install:*:PASS|install:*:FAIL) TESTS_RUN=$((TESTS_RUN+1)) ;; esac
  log "TEST_RESULT [$2] $1 - $3"
}
compute_exit() {
  if [ "$INTERRUPTED" = 1 ]; then EXIT_CODE=3
  elif [ "$INFRA_FAILS" -gt 0 ]; then EXIT_CODE=2
  elif [ "$TEST_FAILS" -gt 0 ]; then EXIT_CODE=1
  elif [ "$TESTS_RUN" -eq 0 ]; then EXIT_CODE=2   # nothing really ran = NOT a success
  else EXIT_CODE=0; fi
}
test_summary() {
  log "==== TEST SUMMARY (which test really ran, which failed) ===="
  while IFS=$'\t' read -r n s d; do log "  [$s] $n - $d"; done < "$RESULTS"
  log "install tests executed: $TESTS_RUN, failed tests: $TEST_FAILS, environment failures: $INFRA_FAILS"
  log "exit code: $EXIT_CODE (0=all passed, 1=test failed, 2=environment failure or nothing ran, 3=interrupted)"
}

# ---------------------------------------------------------------------------
# ADB permission audit helpers. READ-ONLY: nothing here changes any UID,
# permission, capability or SELinux state. Every result (success OR failure)
# is written to $AUDIT and to the timeline; no error output is discarded.
# ---------------------------------------------------------------------------
flat() { tr '\r\n' '  '; }
alog() { echo "$(date -u +%T) $*" >> "$AUDIT"; log "ADB_AUDIT $*"; }

# hd N CMD -> device-side command string: run CMD (stderr merged), print the
# first N lines, and exit with CMD's REAL exit code (a plain pipe would hide it).
hd() { printf 'o=$(%s 2>&1); r=$?; echo "$o" | head -n %s; exit $r' "$2" "$1"; }

# probe LABEL DEVICE_CMD -> classify by the device command's exit code/output.
probe() {
  local label="$1" cmd="$2" out rc status
  out=$(timeout 30 adb shell "$cmd" 2>&1); rc=$?
  if [ $rc -eq 0 ]; then
    status=OK
    echo "$out" | grep -qiE 'permission denied|operation not permitted' && status="PARTIAL(denied text in output)"
  elif [ $rc -eq 124 ]; then
    status=TIMEOUT
  elif echo "$out" | grep -qiE 'permission denied|operation not permitted|not permitted|access denied|not writable'; then
    status=DENIED
  else
    status="FAILED(rc=$rc)"
  fi
  alog "[$status] $label"
  {
    echo "    cmd: $cmd"
    if [ -n "$out" ]; then echo "$out" | head -n 8 | sed 's/^/    | /'; else echo "    | (no output)"; fi
  } >> "$AUDIT"
}

audit_app_uids() {
  alog "--- APP UIDs ($1): app UIDs are per-package (u0_aNNN = 10000+NNN), separate from shell (2000) and system (1000)"
  probe "UIDs of shell/system/installer packages" \
    'o=$(cmd package list packages -U 2>&1); r=$?; echo "$o" | grep -E "package:(android|com.android.shell|com.android.packageinstaller|com.google.android.packageinstaller|com.android.permissioncontroller|com.google.android.permissioncontroller) "; exit $r'
  probe "UIDs of third-party packages (e.g. the APK under test)" \
    'o=$(cmd package list packages -3 -U 2>&1); r=$?; echo "$o" | head -n 10; exit $r'
}

adb_permission_audit() {
  local pre pre_rc post post_rc i
  alog "== 1. IDENTITY BEFORE adb root (the real unprivileged shell)"
  pre=$(timeout 15 adb shell id 2>&1); pre_rc=$?
  alog "[id before adb root] rc=$pre_rc $(echo "$pre" | flat)"
  alog "[id shell - name lookup, reference UID of the shell user] $(timeout 15 adb shell id shell 2>&1 | flat)"

  alog "== 2. adb root attempt (result is recorded, not discarded)"
  ROOT_OUT=$(timeout 20 adb root 2>&1); ROOT_RC=$?
  alog "[adb root] rc=$ROOT_RC output: $(echo "$ROOT_OUT" | flat)"
  timeout 30 adb wait-for-device 2>&1; alog "[adb wait-for-device] rc=$?"
  sleep 3
  post=""; post_rc=1
  for i in 1 2 3 4 5 6 7 8 9 10; do
    post=$(timeout 15 adb shell id 2>&1); post_rc=$?
    [ $post_rc -eq 0 ] && break
    sleep 2
  done
  alog "[id after adb root] rc=$post_rc $(echo "$post" | flat)"
  case "$post" in
    uid=0\(root\)*) ROOT_STATE=GRANTED ;;
    uid=*)          ROOT_STATE=NOT_GRANTED ;;
    *)              ROOT_STATE=UNKNOWN ;;
  esac
  alog "ROOT_STATE=$ROOT_STATE (judged ONLY by the real 'adb shell id' after adb root)"
  case "$ROOT_STATE" in
    NOT_GRANTED) alog "LIMITATION: adbd is NOT running as root on this emulator image. Tests that do not need root still run; every access below shows what the unprivileged shell really could or could not do. No UID/permission/SELinux change was attempted." ;;
    UNKNOWN)     alog "LIMITATION: could not determine the shell identity after adb root (see rc/output above). Tests continue; results below are what actually happened." ;;
  esac

  alog "== 3. Security state (read only)"
  probe "SELinux mode (getenforce)" 'getenforce'
  probe "build flags" 'echo "ro.build.type=$(getprop ro.build.type) ro.debuggable=$(getprop ro.debuggable) ro.secure=$(getprop ro.secure) ro.adb.secure=$(getprop ro.adb.secure)"'

  alog "== 4. Process identities: system_server / installd / adbd (real values from /proc/PID/status)"
  timeout 30 adb shell sh > "$OUT/adb-audit-procs.txt" 2>&1 <<'PROCS_EOF'
for n in system_server installd adbd; do
  pids=$(pidof $n 2>&1)
  case "$pids" in
    "") echo "PROC_SUMMARY name=$n pid=NONE | pidof returned nothing (not running, or not visible to this caller)"; continue ;;
    *[!0-9\ ]*) echo "PROC_SUMMARY name=$n pid=ERROR | pidof said: $pids"; continue ;;
  esac
  for pid in $pids; do
    u=$(grep '^Uid:' /proc/$pid/status 2>&1)
    g=$(grep '^Gid:' /proc/$pid/status 2>&1)
    gr=$(grep '^Groups:' /proc/$pid/status 2>&1)
    c=$(cat /proc/$pid/attr/current 2>&1)
    echo "PROC_SUMMARY name=$n pid=$pid | $u | $g | $gr | selinux=$c"
  done
done
echo "--- ps (PID UID GID USER GROUP LABEL NAME)"
o=$(ps -A -o PID,UID,GID,USER,GROUP,LABEL,NAME 2>&1); r=$?
echo "ps rc=$r, total lines visible to this caller: $(echo "$o" | wc -l)"
[ $r -ne 0 ] && echo "$o" | head -n 3
echo "$o" | grep -E 'PID|system_server|installd|adbd'
PROCS_EOF
  alog "[process identity script] rc=$?"
  grep '^PROC_SUMMARY' "$OUT/adb-audit-procs.txt" | while IFS= read -r l; do alog "$l"; done
  { echo "    --- full output of the process identity script:"; sed 's/^/    | /' "$OUT/adb-audit-procs.txt"; } >> "$AUDIT"

  alog "== 5. Diagnostic resources, one by one (exit code of each real access attempt)"
  probe "dmesg read" "$(hd 2 'dmesg')"
  probe "dmesg_restrict sysctl" 'cat /proc/sys/kernel/dmesg_restrict'
  probe "kptr_restrict sysctl" 'cat /proc/sys/kernel/kptr_restrict'
  probe "perf_event_paranoid sysctl" 'cat /proc/sys/kernel/perf_event_paranoid'
  probe "tracefs mount entry" 'grep tracefs /proc/mounts'
  for d in /sys/kernel/tracing /sys/kernel/debug/tracing; do
    probe "tracefs read tracing_on ($d)" "cat $d/tracing_on"
    probe "tracefs list events ($d)" "$(hd 3 "ls $d/events")"
    probe "tracefs write access trace_marker ($d)" "[ -e $d/trace_marker ] || { echo 'path missing'; exit 3; }; [ -w $d/trace_marker ] && echo writable || { echo 'exists but not writable'; exit 13; }"
  done
  probe "tombstones dir metadata (/data/tombstones)" 'ls -ld /data/tombstones'
  probe "tombstones dir listing (/data/tombstones)" "$(hd 5 'ls -l /data/tombstones')"
  probe "ANR dir listing (/data/anr)" "$(hd 5 'ls -l /data/anr')"
  probe "dropbox via dumpsys" "$(hd 3 'dumpsys dropbox')"
  probe "logcat crash buffer" "$(hd 3 'logcat -b crash -d -t 3')"
  probe "logcat all buffers" "$(hd 3 'logcat -b all -d -t 3')"
  probe "/data/system listing" "$(hd 3 'ls /data/system')"
  probe "/proc/1/status read" "$(hd 3 'cat /proc/1/status')"
  probe "write to /data/local/tmp" 'touch /data/local/tmp/.audit_w && rm -f /data/local/tmp/.audit_w && echo writable'

  alog "== 6. App UIDs before the install tests"
  audit_app_uids "before install tests"
  alog "ADB_PERMISSION_AUDIT main checks complete"
}

# Called from finalize(): reports what each collector really produced, so a
# denied/empty source is visible instead of silently missing from the timeline.
audit_collection_results() {
  local f p n e lines
  alog "== 7. Collection results (files written by watchers/collectors)"
  for f in trace-setup.log trace.log dmesg.log logcat.log uid-watch.log dmesg-final.log crash-buffer.log dropbox.log tombstones-pull.log; do
    p="$OUT/$f"
    if [ ! -e "$p" ]; then alog "[MISSING] $f (never created)"; continue; fi
    n=$(wc -l < "$p")
    lines=5; [ "$f" = "trace-setup.log" ] && lines=1000
    e=$(head -n $lines "$p" | grep -m1 -iE 'permission denied|not permitted|cannot open|cannot enable|no such file|not found|adb: error|error:|inaccessible')
    if [ ! -s "$p" ]; then alog "[EMPTY] $f"
    elif [ -n "$e" ]; then alog "[ERROR-TEXT] $f ($n lines): $e"
    else alog "[COLLECTED] $f ($n lines)"; fi
  done
  alog "[tombstones pulled] $(find "$OUT/tombstones" -type f 2>/dev/null | wc -l) file(s)"
}

API=35
IMG="system-images;android-${API};google_apis;x86_64"
SDK="${ANDROID_HOME:-$ANDROID_SDK_ROOT}"
export PATH="$SDK/cmdline-tools/latest/bin:$SDK/platform-tools:$SDK/emulator:$SDK/build-tools/35.0.0:$PATH"

# ONE fixed Android home for avdmanager, emulator and adb.
# Root cause of "Unknown AVD name [t]": avdmanager created the AVD in
# $HOME/.config/.android/avd, while the emulator only searches
# $ANDROID_AVD_HOME, $ANDROID_SDK_HOME/avd and $HOME/.android/avd.
# Setting ANDROID_AVD_HOME explicitly makes both tools use the same directory.
export ANDROID_USER_HOME="$HOME/.android"
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
export ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
mkdir -p "$ANDROID_AVD_HOME"
log "android env: HOME=$HOME XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-<unset>} ANDROID_USER_HOME=$ANDROID_USER_HOME ANDROID_AVD_HOME=$ANDROID_AVD_HOME ANDROID_EMULATOR_HOME=$ANDROID_EMULATOR_HOME ANDROID_SDK_HOME=${ANDROID_SDK_HOME:-<unset>} SDK=$SDK"

EMU_PID=""; WATCH_PID=""; WD=""; FINALIZED=""

finalize() {
  [ -n "$FINALIZED" ] && return
  FINALIZED=1
  log "collect crash evidence"
  timeout 30 adb logcat -b crash -d > "$OUT/crash-buffer.log" 2>&1
  timeout 30 adb shell dmesg > "$OUT/dmesg-final.log" 2>&1
  timeout 60 adb pull /data/tombstones "$OUT/tombstones" > "$OUT/tombstones-pull.log" 2>&1
  echo "adb pull exit code: $?" >> "$OUT/tombstones-pull.log"
  timeout 60 adb shell dumpsys dropbox --print > "$OUT/dropbox.log" 2>&1
  sleep 2
  pkill -f "adb logcat"; pkill -f "dmesg -w"; pkill -f trace_pipe
  [ -n "$WATCH_PID" ] && kill "$WATCH_PID" 2>/dev/null
  alog "[id at finalize] $(timeout 15 adb shell id 2>&1 | flat)"
  audit_collection_results
  python3 ci/uidreport.py "$OUT" > "$OUT/uid-report.txt" 2>&1
  result uid_change_report INFO "$(head -n 1 "$OUT/uid-report.txt" | tr '\t' ' ') (details: uid-report.txt)"
  [ "$INTERRUPTED" = 1 ] && result run_completion INFRA_FAIL "interrupted by the 25-minute watchdog or a cancel"
  compute_exit
  test_summary
  log "merging into MASTER-TIMELINE.log"
  timeout 120 python3 ci/merge.py "$OUT" > "$OUT/merge-output.txt" 2>&1
  for f in "$OUT"/*.log; do
    [ "$(stat -c %s "$f")" -gt 8000000 ] && tail -c 8000000 "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  done
  log "done"
  [ -n "$EMU_PID" ] && kill "$EMU_PID" 2>/dev/null
  pkill -f qemu-system 2>/dev/null
  adb kill-server >/dev/null 2>&1
  [ -n "$WD" ] && kill "$WD" 2>/dev/null
}
trap 'INTERRUPTED=1; log "TERM/INT received (watchdog or cancel)"; finalize; compute_exit; exit "$EXIT_CODE"' TERM INT

# watchdog: stop after 25 minutes no matter what
( sleep 1500; kill -TERM $$ ) >/dev/null 2>&1 &
WD=$!

log "setup: enable KVM"
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules >/dev/null
sudo udevadm control --reload-rules
sudo udevadm trigger --name-match=kvm
ls -l /dev/kvm | tee -a "$TL"
adb kill-server >/dev/null 2>&1
adb start-server >/dev/null 2>&1 </dev/null

log "setup: install emulator + system image $IMG"
yes | sdkmanager --licenses >/dev/null 2>&1
sdkmanager "platform-tools" "emulator" "build-tools;35.0.0" "platforms;android-${API}" "$IMG" > "$OUT/sdkmanager.log" 2>&1
# Root cause #2 (from diagnostics.txt): qemu failed with
# "libpulse.so.0: cannot open shared object file", so the emulator could not
# start even with a correct AVD. Install it, then verify below.
log "setup: emulator runtime libraries (libpulse0)"
{ sudo apt-get update -qq; sudo apt-get install -y -qq libpulse0; } > "$OUT/apt.log" 2>&1
log "apt exit code: $? (see apt.log)"
echo no | avdmanager create avd -n t -k "$IMG" --force >> "$OUT/sdkmanager.log" 2>&1
log "avdmanager create exit code: $?"

# ---- verify setup for real (no assumptions) --------------------------------
# NOTE: a bare `ldd` on the emulator binaries is NOT a valid check: the emulator
# launcher sets LD_LIBRARY_PATH for its own bundled libs (libQt6*, libandroid-emu-*,
# libc++ ...), so ldd reports them "not found" although they load fine at run time.
# The real check is to RUN the emulator the way it will really be started.
SETUP_OK=1
EMU_VER_OUT=$(timeout 60 emulator -version 2>&1); EMU_VER_RC=$?
if echo "$EMU_VER_OUT" | grep -qE 'error while loading shared libraries|cannot open shared object file'; then
  result emulator_runtime INFRA_FAIL "emulator -version cannot load a library: $(echo "$EMU_VER_OUT" | grep -E 'error while loading|cannot open shared' | head -n 2 | tr '\n' ' ')"
  SETUP_OK=0
elif ! echo "$EMU_VER_OUT" | grep -q 'Android emulator version'; then
  result emulator_runtime INFRA_FAIL "emulator -version rc=$EMU_VER_RC printed no version: $(echo "$EMU_VER_OUT" | head -n 3 | tr '\n' ' ')"
  SETUP_OK=0
else
  result emulator_runtime PASS "emulator -version ran: $(echo "$EMU_VER_OUT" | grep -m1 'Android emulator version')"
fi

if [ -f "$ANDROID_AVD_HOME/t.ini" ] && [ -d "$ANDROID_AVD_HOME/t.avd" ]; then AVD_FILES=1; else AVD_FILES=0; fi
if [ "$SETUP_OK" = 1 ]; then
  LISTED=$(timeout 60 emulator -list-avds 2>&1)
  if [ "$AVD_FILES" = 1 ] && echo "$LISTED" | grep -qx t; then
    result avd_setup PASS "t.ini + t.avd in ANDROID_AVD_HOME=$ANDROID_AVD_HOME and 'emulator -list-avds' lists t"
  else
    result avd_setup INFRA_FAIL "files_in_ANDROID_AVD_HOME=$AVD_FILES, emulator -list-avds said: $(echo "$LISTED" | tr '\n' ' ')"
    log "where is t.ini? $(find "$HOME" -maxdepth 6 -name t.ini 2>/dev/null | tr '\n' ' ')"
    SETUP_OK=0
  fi
else
  if [ "$AVD_FILES" = 1 ]; then
    result avd_setup INFRA_FAIL "files exist in $ANDROID_AVD_HOME but 'emulator -list-avds' was not checked (emulator cannot run, see emulator_runtime)"
  else
    result avd_setup INFRA_FAIL "t.ini/t.avd NOT in $ANDROID_AVD_HOME; found elsewhere: $(find "$HOME" -maxdepth 6 -name t.ini 2>/dev/null | tr '\n' ' ')"
  fi
fi

{
  echo "--- env"; env | grep -E '^(HOME|XDG_|ANDROID_)' | sort
  echo "--- emulator -version (rc=$EMU_VER_RC)"; echo "$EMU_VER_OUT" | head -n 5
  echo "--- ls ANDROID_AVD_HOME"; ls -la "$ANDROID_AVD_HOME" 2>&1
  echo "--- avds"; emulator -list-avds 2>&1
  echo "--- avdmanager"; avdmanager list avd 2>&1
  echo "--- installed"; sdkmanager --list_installed 2>&1
  echo "--- cpu/kvm"; grep -c -E 'vmx|svm' /proc/cpuinfo; nproc; free -m; df -h /
} > "$OUT/diagnostics.txt" 2>&1
sync_out

BOOT=0; BOOT_WHY=""
if [ "$SETUP_OK" = "1" ]; then
  log "boot emulator"
  nohup emulator -avd t -no-window -no-audio -no-boot-anim -no-snapshot -no-metrics \
    -gpu swiftshader_indirect -accel on -memory 4096 -cores 4 > "$OUT/emulator.log" 2>&1 </dev/null &
  EMU_PID=$!
  BOOT_WHY="sys.boot_completed not 1 after $((110*4)) seconds"
  for i in $(seq 1 110); do
    if ! kill -0 "$EMU_PID" 2>/dev/null; then
      log "EMULATOR EXITED EARLY"
      tail -60 "$OUT/emulator.log" | while IFS= read -r l; do log "emulator.log> $l"; done
      BOOT_WHY="emulator process exited early, last line: $(tail -n 1 "$OUT/emulator.log")"
      break
    fi
    if [ "$(timeout 10 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; then BOOT=1; BOOT_WHY=""; break; fi
    sleep 4
  done
  log "boot_completed=$BOOT"
  if [ "$BOOT" = "1" ]; then
    result emulator_boot PASS "sys.boot_completed=1 (poll $i of 110)"
  else
    result emulator_boot INFRA_FAIL "$BOOT_WHY"
  fi
else
  BOOT_WHY="setup verification failed (see emulator_runtime / avd_setup)"
  log "boot_completed=0 (emulator not started: $BOOT_WHY)"
  result emulator_boot NOT_RUN "$BOOT_WHY"
fi

run_tests() {
  # Real ADB permission audit: records `adb root` result, `adb shell id` before/after,
  # system_server/installd/adbd UID/GID/groups, per-resource access. Never gates the tests:
  # if root is not granted, the non-root tests below still run and the limitation is reported.
  adb_permission_audit
  result adb_permission_audit INFO "ROOT_STATE=$ROOT_STATE (see ADB_PERMISSION_AUDIT; informational, not pass/fail)"
  {
    echo "--- root state (from audit)"; echo "ROOT_STATE=$ROOT_STATE"
    echo "--- uname"; timeout 10 adb shell uname -a
    echo "--- android"; timeout 10 adb shell getprop ro.build.fingerprint
    echo "--- incfs in kernel"; timeout 10 adb shell 'grep -i incfs /proc/filesystems'
    echo "--- incremental props"; timeout 10 adb shell getprop | grep -i incremental
  } > "$OUT/environment.txt" 2>&1

  # clock sync point: host epoch + device uptime (used by merge.py to align all sources)
  UP=$(timeout 10 adb shell cat /proc/uptime | awk '{print $1}' | tr -d '\r')
  echo "$(date -u +%s.%N) $UP" > "$OUT/sync.txt"

  # kernel tracing: who executed what, uid changes, signals, mounts, incfs events
  timeout 30 adb shell 'sh' <<'EOF' > "$OUT/trace-setup.log" 2>&1
T=/sys/kernel/tracing
[ -d $T/events ] || mount -t tracefs nodev $T
[ -d $T/events ] || T=/sys/kernel/debug/tracing
echo 0 > $T/tracing_on
echo > $T/trace
echo mono > $T/trace_clock
echo 16384 > $T/buffer_size_kb
for e in sched/sched_process_fork sched/sched_process_exec sched/sched_process_exit; do
  echo 1 > $T/events/$e/enable 2>&1 || echo "cannot enable $e"
done
# Only the dangerous signals (6=ABRT 9=KILL 11=SEGV); the unfiltered event was 36k lines of noise.
echo 'sig==6||sig==9||sig==11' > $T/events/signal/signal_generate/filter 2>&1
echo 1 > $T/events/signal/signal_generate/enable 2>&1 || echo "cannot enable signal_generate"
# Print the user-space call stack (library+offset) of every traced event, so the FUNCTION that calls
# setuid is visible, not just the process.
echo 1 > $T/options/userstacktrace 2>&1 || echo "cannot enable userstacktrace"
echo 1 > $T/options/sym-userobj 2>&1 || echo "cannot enable sym-userobj"
# This emulator kernel has NO syscalls/sys_enter_* events (seen in trace-setup.log), so UID-changing
# syscalls were never traced. Use raw_syscalls with an id filter (x86_64: setuid=105 setreuid=113
# setresuid=117 setfsuid=122 capset=126). Arguments are printed, so setuid(0) shows as "NR 105 (0,".
if [ -d $T/events/raw_syscalls/sys_enter ]; then
  echo 'id==105||id==113||id==117||id==122||id==126' > $T/events/raw_syscalls/sys_enter/filter 2>&1 || echo "cannot set raw_syscalls filter"
  echo 1 > $T/events/raw_syscalls/sys_enter/enable 2>&1 && echo "raw_syscalls UID filter enabled" || echo "cannot enable raw_syscalls"
else
  echo "raw_syscalls tracepoint not available in this kernel"
fi
[ -d $T/events/incfs ] && echo 1 > $T/events/incfs/enable
echo 1 > $T/tracing_on
echo "tracefs dir: $T"
EOF
  adb logcat -b all -v threadtime,uid,UTC,year > "$OUT/logcat.log" 2>&1 </dev/null &
  adb shell dmesg -w > "$OUT/dmesg.log" 2>&1 </dev/null &
  ( while true; do
      echo "== $(date -u +%s.%3N)"
      timeout 10 adb shell 'ps -A -o PID,UID,USER,NAME | grep -E "system_server|installd|incfs|incremental|vold"' 2>&1
      sleep 1
    done ) > "$OUT/uid-watch.log" 2>&1 </dev/null &
  WATCH_PID=$!

  # Run the install as UID 1000 (system): not root, not shell. adbd stays root (needed to read the kernel trace),
  # but the programs adb starts for the install (abb for abb_exec, cmd as fallback) are bind-mounted over with
  # wrappers that re-exec the REAL binary as uid 1000 through su. stdin/stdout stay connected, so the
  # incremental data stream still works. Proof of the real uid goes to wrap.log / uid1000-setup.log.
  timeout 30 adb shell 'ps -A -o PID,PPID,UID,USER,NAME' > "$OUT/ps-before-install.txt" 2>&1
  timeout 60 adb shell sh > "$OUT/uid1000-setup.log" 2>&1 <<'WRAP_EOF'
for b in cmd abb; do
  if [ -x /system/bin/$b ]; then
    cp /system/bin/$b /data/local/tmp/$b.real && chmod 755 /data/local/tmp/$b.real
    {
      echo '#!/system/bin/sh'
      echo "echo \"\$(date +%s) $b wrapper called as: \$(id)\" >> /data/local/tmp/wrap.log"
      echo "su 1000 id >> /data/local/tmp/wrap.log 2>&1"
      echo "exec su 1000 /data/local/tmp/$b.real \"\$@\""
    } > /data/local/tmp/$b.wrap
    chmod 755 /data/local/tmp/$b.wrap
    mount --bind /data/local/tmp/$b.wrap /system/bin/$b && echo "bind-mounted wrapper over /system/bin/$b" || echo "FAILED to bind-mount /system/bin/$b"
  else
    echo "/system/bin/$b not present"
  fi
done
echo "--- sanity: su 1000 id"
su 1000 id 2>&1
WRAP_EOF
  alog "[uid1000 wrapper setup] $(flat < "$OUT/uid1000-setup.log")"
  log "incremental install tests"
  keytool -genkeypair -keystore /tmp/k.jks -storepass android -keypass android \
    -alias a -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=test" >/dev/null 2>&1
  shopt -s nullglob
  APKS=(apk/*.apk)
  if [ ${#APKS[@]} -eq 0 ]; then
    log "no APK in apk/ - generating a 200MB test APK so incremental install is exercised"
    G=/tmp/gen; rm -rf "$G"; mkdir -p "$G/assets"
    cat > "$G/AndroidManifest.xml" <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.example.incrtest">
  <application android:label="IncrTest" android:hasCode="false"/>
</manifest>
XML
    ( cd "$G" && \
      aapt2 link -o base.apk -I "$SDK/platforms/android-${API}/android.jar" \
        --manifest AndroidManifest.xml --min-sdk-version 24 --target-sdk-version ${API} \
        && head -c 200000000 /dev/urandom > assets/big.bin \
        && zip -q -0 base.apk assets/big.bin \
        && zipalign -f -p 4 base.apk IncrTest.apk ) >> "$OUT/generate-apk.log" 2>&1
    mkdir -p apk-gen && cp "$G/IncrTest.apk" apk-gen/ 2>/dev/null
    APKS=(apk-gen/*.apk)
  fi
  if [ ${#APKS[@]} -eq 0 ]; then
    log "FAILED to generate test APK, see generate-apk.log"
    result install_tests INFRA_FAIL "no APK in apk/ and test APK generation failed (see generate-apk.log)"
  fi
  for apk in "${APKS[@]}"; do
    name=$(basename "$apk" .apk)
    log "signing $name (v2+v4)"
    apksigner sign --ks /tmp/k.jks --ks-pass pass:android --v4-signing-enabled true \
      --out "/tmp/$name-signed.apk" "$apk" >> "$OUT/install-$name.log" 2>&1
    SIGN_RC=$?
    if [ $SIGN_RC -ne 0 ] || [ ! -f "/tmp/$name-signed.apk" ]; then
      result "install:$name" INFRA_FAIL "apksigner failed (rc=$SIGN_RC), install not attempted (see install-$name.log)"
      continue
    fi
    log "START adb install --incremental $name"
    timeout 600 adb install --incremental -r "/tmp/$name-signed.apk" >> "$OUT/install-$name.log" 2>&1
    INST_RC=$?
    log "END install $name, exit code: $INST_RC"
    sleep 5
    ALIVE=1
    if timeout 20 adb shell echo alive >/dev/null 2>&1; then
      log "device still alive after $name"
    else
      ALIVE=0
      log "DEVICE NOT RESPONDING after $name"
    fi
    EMU_ALIVE=1
    if kill -0 "$EMU_PID" 2>/dev/null; then log "emulator process alive"; else EMU_ALIVE=0; log "EMULATOR PROCESS DIED"; fi
    if [ $INST_RC -eq 0 ] && grep -q '^Success' "$OUT/install-$name.log" && [ $ALIVE -eq 1 ] && [ $EMU_ALIVE -eq 1 ]; then
      result "install:$name" PASS "adb install --incremental rc=0 with Success; device and emulator alive afterwards"
    else
      result "install:$name" FAIL "install rc=$INST_RC (124=timeout), Success_in_log=$(grep -c '^Success' "$OUT/install-$name.log"), device_alive=$ALIVE, emulator_alive=$EMU_ALIVE"
    fi
  done
  timeout 30 adb shell 'umount /system/bin/cmd; umount /system/bin/abb; cat /data/local/tmp/wrap.log' > "$OUT/wrap.log" 2>&1
  alog "[uid evidence recorded by the wrappers] $(head -c 1500 "$OUT/wrap.log" | flat)"
  timeout 30 adb shell 'ps -A -o PID,PPID,UID,USER,NAME' > "$OUT/ps-after-install.txt" 2>&1
  timeout 120 adb shell 'cat /sys/kernel/tracing/trace 2>/dev/null || cat /sys/kernel/debug/tracing/trace' 2>&1 | head -c 40000000 > "$OUT/trace.log"
  timeout 60 adb logcat -b all -d -v threadtime,uid,UTC,year > "$OUT/logcat.log" 2>&1
  timeout 30 adb shell dmesg > "$OUT/dmesg.log" 2>&1
  # app UIDs after install (the installed test package gets its own u0_aNNN UID)
  alog "== 8. App UIDs and shell identity after the install tests"
  alog "[id after install tests] $(timeout 15 adb shell id 2>&1 | flat)"
  audit_app_uids "after install tests"
}

if [ "$BOOT" = "1" ]; then
  run_tests
else
  log "emulator did not boot - install tests NOT RUN (see emulator.log and diagnostics.txt)"
  result install_tests NOT_RUN "emulator not booted: $BOOT_WHY"
  result adb_permission_audit NOT_RUN "emulator not booted: $BOOT_WHY"
  alog "ADB_PERMISSION_AUDIT NOT EXECUTED: emulator did not boot (boot_completed=0), so no real ADB permission data exists"
fi

finalize
exit "$EXIT_CODE"
