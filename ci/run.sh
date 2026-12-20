#!/usr/bin/env bash
# Boots an Android emulator (with its own kernel) on the GitHub runner,
# runs an incremental install, and records everything with timestamps.
# At the end ci/merge.py merges all sources into ONE file: MASTER-TIMELINE.log
# Safety: a watchdog stops everything after 25 minutes and partial logs are
# copied to /tmp/out after every step, so a report is ALWAYS saved.
set +e
OUT=ci/out
mkdir -p "$OUT" /tmp/out
TL="$OUT/timeline.log"
AUDIT="$OUT/adb-permission-audit.txt"   # becomes the ADB_PERMISSION_AUDIT section of MASTER-TIMELINE.log
: > "$AUDIT"
ROOT_STATE="UNKNOWN"
sync_out() { cp -r "$OUT"/. /tmp/out/ 2>/dev/null; }
log() { echo "$(date -u +%s.%3N) [RUNSH] $*" | tee -a "$TL"; sync_out; }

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
trap 'log "TERM/INT received (watchdog or cancel)"; finalize; exit 0' TERM INT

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
echo no | avdmanager create avd -n t -k "$IMG" --force >> "$OUT/sdkmanager.log" 2>&1
{
  echo "--- emulator -version"; emulator -version 2>&1 | head -5
  echo "--- avds"; emulator -list-avds 2>&1
  echo "--- avdmanager"; avdmanager list avd 2>&1
  echo "--- installed"; sdkmanager --list_installed 2>&1
  echo "--- cpu/kvm"; grep -c -E 'vmx|svm' /proc/cpuinfo; nproc; free -m; df -h /
} > "$OUT/diagnostics.txt" 2>&1
sync_out

log "boot emulator"
nohup emulator -avd t -no-window -no-audio -no-boot-anim -no-snapshot -no-metrics \
  -gpu swiftshader_indirect -accel on -memory 4096 -cores 4 > "$OUT/emulator.log" 2>&1 </dev/null &
EMU_PID=$!
BOOT=0
for i in $(seq 1 110); do
  if ! kill -0 "$EMU_PID" 2>/dev/null; then
    log "EMULATOR EXITED EARLY"
    tail -60 "$OUT/emulator.log" | while IFS= read -r l; do log "emulator.log> $l"; done
    break
  fi
  if [ "$(timeout 10 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; then BOOT=1; break; fi
  sleep 4
done
log "boot_completed=$BOOT"

run_tests() {
  # Real ADB permission audit: records `adb root` result, `adb shell id` before/after,
  # system_server/installd/adbd UID/GID/groups, per-resource access. Never gates the tests:
  # if root is not granted, the non-root tests below still run and the limitation is reported.
  adb_permission_audit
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
echo 65536 > $T/buffer_size_kb
for e in sched/sched_process_exec sched/sched_process_exit signal/signal_generate \
  syscalls/sys_enter_setuid syscalls/sys_enter_setresuid syscalls/sys_enter_setreuid \
  syscalls/sys_enter_setfsuid syscalls/sys_enter_setgid syscalls/sys_enter_setresgid \
  syscalls/sys_enter_capset syscalls/sys_enter_mount syscalls/sys_enter_umount2; do
  echo 1 > $T/events/$e/enable 2>&1 || echo "cannot enable $e"
done
[ -d $T/events/incfs ] && echo 1 > $T/events/incfs/enable
echo 1 > $T/tracing_on
echo "tracefs dir: $T"
EOF
  adb shell 'cat /sys/kernel/tracing/trace_pipe 2>/dev/null || cat /sys/kernel/debug/tracing/trace_pipe' > "$OUT/trace.log" 2>&1 </dev/null &
  adb logcat -b all -v threadtime,uid,UTC,year > "$OUT/logcat.log" 2>&1 </dev/null &
  adb shell dmesg -w > "$OUT/dmesg.log" 2>&1 </dev/null &
  ( while true; do
      echo "== $(date -u +%s.%3N)"
      timeout 10 adb shell 'ps -A -o PID,UID,USER,NAME | grep -E "system_server|installd|incfs|incremental|vold"' 2>&1
      sleep 1
    done ) > "$OUT/uid-watch.log" 2>&1 </dev/null &
  WATCH_PID=$!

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
    [ ${#APKS[@]} -eq 0 ] && log "FAILED to generate test APK, see generate-apk.log"
  fi
  for apk in "${APKS[@]}"; do
    name=$(basename "$apk" .apk)
    log "signing $name (v2+v4)"
    apksigner sign --ks /tmp/k.jks --ks-pass pass:android --v4-signing-enabled true \
      --out "/tmp/$name-signed.apk" "$apk" >> "$OUT/install-$name.log" 2>&1
    log "START adb install --incremental $name"
    timeout 600 adb install --incremental -r "/tmp/$name-signed.apk" >> "$OUT/install-$name.log" 2>&1
    log "END install $name, exit code: $?"
    sleep 5
    if timeout 20 adb shell echo alive >/dev/null 2>&1; then
      log "device still alive after $name"
    else
      log "DEVICE NOT RESPONDING after $name"
    fi
    kill -0 "$EMU_PID" 2>/dev/null && log "emulator process alive" || log "EMULATOR PROCESS DIED"
  done
  # app UIDs after install (the installed test package gets its own u0_aNNN UID)
  alog "== 8. App UIDs and shell identity after the install tests"
  alog "[id after install tests] $(timeout 15 adb shell id 2>&1 | flat)"
  audit_app_uids "after install tests"
}

if [ "$BOOT" = "1" ]; then
  run_tests
else
  log "emulator did not boot - skipping install tests (see emulator.log and diagnostics.txt)"
  alog "ADB_PERMISSION_AUDIT NOT EXECUTED: emulator did not boot (boot_completed=0), so no real ADB permission data exists"
fi

finalize
exit 0
