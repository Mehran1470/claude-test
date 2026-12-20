#!/usr/bin/env bash
# Boots an Android emulator (with its own kernel) on the GitHub runner,
# runs an incremental install, and records everything with timestamps.
# At the end ci/merge.py merges all sources into ONE file: MASTER-TIMELINE.log
# The risky part is isolated: if it dies, the script keeps going and always saves logs.
set +e
OUT=ci/out
mkdir -p "$OUT"
TL="$OUT/timeline.log"
log() { echo "$(date -u +%s.%3N) [RUNSH] $*" | tee -a "$TL"; }

API=35
IMG="system-images;android-${API};google_apis;x86_64"
SDK="${ANDROID_HOME:-$ANDROID_SDK_ROOT}"
export PATH="$SDK/cmdline-tools/latest/bin:$SDK/platform-tools:$SDK/emulator:$SDK/build-tools/35.0.0:$PATH"

log "setup: enable KVM"
echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm4all.rules >/dev/null
sudo udevadm control --reload-rules
sudo udevadm trigger --name-match=kvm
ls -l /dev/kvm | tee -a "$TL"

log "setup: install emulator + system image $IMG"
yes | sdkmanager --licenses >/dev/null 2>&1
sdkmanager "platform-tools" "emulator" "build-tools;35.0.0" "platforms;android-${API}" "$IMG" > "$OUT/sdkmanager.log" 2>&1
echo no | avdmanager create avd -n t -k "$IMG" --force >> "$OUT/sdkmanager.log" 2>&1

log "boot emulator"
nohup emulator -avd t -no-window -no-audio -no-boot-anim -no-snapshot \
  -gpu swiftshader_indirect -accel on -memory 4096 -cores 4 > "$OUT/emulator.log" 2>&1 &
EMU_PID=$!
timeout 120 adb wait-for-device
for i in $(seq 1 90); do
  [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ] && break
  sleep 4
done
log "boot_completed=$(adb shell getprop sys.boot_completed | tr -d '\r')"
adb root >/dev/null 2>&1; sleep 3

{
  echo "--- uname"; adb shell uname -a
  echo "--- android"; adb shell getprop ro.build.fingerprint
  echo "--- incfs in kernel"; adb shell 'grep -i incfs /proc/filesystems'
  echo "--- incremental props"; adb shell getprop | grep -i incremental
} > "$OUT/environment.txt" 2>&1

# clock sync point: host epoch + device uptime (used by merge.py to align all sources)
UP=$(adb shell cat /proc/uptime | awk '{print $1}' | tr -d '\r')
echo "$(date -u +%s.%N) $UP" > "$OUT/sync.txt"

# kernel tracing: who executed what, uid changes, signals, mounts, incfs events
adb shell 'sh' <<'EOF' > "$OUT/trace-setup.log" 2>&1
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
adb shell 'cat /sys/kernel/tracing/trace_pipe 2>/dev/null || cat /sys/kernel/debug/tracing/trace_pipe' > "$OUT/trace.log" 2>&1 &

# background recorders (all timestamped)
adb logcat -b all -v threadtime,uid,UTC,year > "$OUT/logcat.log" 2>&1 &
adb shell dmesg -w > "$OUT/dmesg.log" 2>&1 &
( while true; do
    echo "== $(date -u +%s.%3N)"
    adb shell 'ps -A -o PID,UID,USER,NAME | grep -E "system_server|installd|incfs|incremental|vold"' 2>&1
    sleep 1
  done ) > "$OUT/uid-watch.log" 2>&1 &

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

log "collect crash evidence"
adb logcat -b crash -d > "$OUT/crash-buffer.log" 2>&1
adb shell dmesg > "$OUT/dmesg-final.log" 2>&1
adb pull /data/tombstones "$OUT/tombstones" >/dev/null 2>&1
adb shell dumpsys dropbox --print > "$OUT/dropbox.log" 2>&1
sleep 2
pkill -f "adb logcat"; pkill -f "dmesg -w"; pkill -f trace_pipe

log "merging into MASTER-TIMELINE.log"
python3 ci/merge.py "$OUT" > "$OUT/merge-output.txt" 2>&1

for f in "$OUT"/*.log; do
  [ "$(stat -c %s "$f")" -gt 8000000 ] && tail -c 8000000 "$f" > "$f.tmp" && mv "$f.tmp" "$f"
done
log "done"
kill "$EMU_PID" 2>/dev/null
exit 0
