#!/system/bin/sh
# Runs ON the device (as root via adb root). OBSERVE-ONLY: never kills, never changes UIDs.
# Polls /proc/*/status and reports every UID change / every new uid-0 child of a uid-1000 parent.
# Lines tagged DEFEX_SIM are the ones Samsung's DEFEX would act on (1000 -> 0).
# For those, it records exe, cmdline, parent and open file descriptors (= which file/binary).
echo "UIDWATCH start epoch=$(date +%s) uptime=$(cut -d' ' -f1 /proc/uptime)"
while :; do
  for d in /proc/[0-9]*; do
    p=${d#/proc/}; u=""; pp=""; nm=""
    while read k v r; do
      case $k in
        Name:) nm=$v ;;
        PPid:) pp=$v ;;
        Uid:) u=$v; break ;;
      esac
    done 2>/dev/null < $d/status
    [ -z "$u" ] && continue
    eval "o=\$U_$p; on=\$N_$p"
    if [ "$o" != "$u" ]; then
      eval "po=\$U_$pp; pn=\$N_$pp"
      tag=""
      if [ -z "$o" ]; then
        [ "$u" = 0 ] && [ "$po" = 1000 ] && tag="DEFEX_SIM new-uid0-child-of-uid1000"
      else
        [ "$o" = 1000 ] && [ "$u" = 0 ] && tag="DEFEX_SIM uid1000-to-0"
        [ -z "$tag" ] && tag="UID_CHANGE"
      fi
      if [ -n "$tag" ]; then
        echo "== $(date +%s).$(date +%N | cut -c1-3) $tag pid=$p name=$nm old_name=$on old_uid=${o:-NEW} new_uid=$u ppid=$pp parent=$pn parent_uid=$po"
        echo "   exe=$(readlink $d/exe 2>&1)"
        echo "   cmdline=$(tr '\0' ' ' 2>&1 < $d/cmdline | head -c 300)"
        echo "   selinux=$(cat $d/attr/current 2>&1)"
        case "$tag" in DEFEX_SIM*) ls -l $d/fd 2>&1 | head -n 20 | sed 's/^/   fd| /' ;; esac
      fi
    fi
    eval "U_$p=\"$u\"; N_$p=\"$nm\""
  done
done
