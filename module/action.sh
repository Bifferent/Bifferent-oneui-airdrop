#!/system/bin/sh
# KSU module action: restart the whole share/mosey stack.
# Use after changing "谁可以与您分享" back to 任何人 if devices are no longer discovered.
MODDIR=${0%/*}
LOG=/data/adb/mosey_boot.log
log() { echo "[$(date '+%m-%d %H:%M:%S')] [action] $*" >> "$LOG"; }
# Serialize action with service.sh using the same BusyBox lock file.
LOCKDIR=/data/adb/mosey_service.lock.d
# mkdir lock with PID liveness check.
# v1.15: the old "busybox flock -n FILE sh $0 --locked" leaked its lock fd into every child
# (mosey_server, watcher, cache loop). Those children never exited, so the lock was never
# released and every later action.sh silently exited rc=1 without logging a single line.
lock_acquire() {
  if mkdir "$LOCKDIR" 2>/dev/null; then echo $$ > "$LOCKDIR/pid"; return 0; fi
  OTHER=$(cat "$LOCKDIR/pid" 2>/dev/null)
  if [ -n "$OTHER" ] && kill -0 "$OTHER" 2>/dev/null; then return 1; fi
  rm -rf "$LOCKDIR" 2>/dev/null
  mkdir "$LOCKDIR" 2>/dev/null || return 1
  echo $$ > "$LOCKDIR/pid"; return 0
}
if ! lock_acquire; then
  log "lock busy (pid $(cat "$LOCKDIR/pid" 2>/dev/null)), another mosey task is running; skip"
  exit 1
fi
trap 'rm -rf "$LOCKDIR"' EXIT INT TERM HUP


log "restarting share stack"
/data/adb/ksud sepolicy apply "$MODDIR/sepolicy.rule" >/dev/null 2>&1

# restart HAL / daemon
pkill -x mosey_server 2>/dev/null; sleep 1
P=$(pidof mosey_server); if [ -n "$P" ]; then kill -9 $P 2>/dev/null; sleep 1; fi
nsenter -t 1 -m -- /system/bin/sh -c 'setenforce 0; (runcon u:r:mosey_server:s0 /vendor/bin/mosey_server >/data/adb/mosey_server.log 2>&1 &); sleep 1; setenforce 1' 9>&-
# NOTE: wonder0 only appears after MoseyApp/GMS asks the HAL to start mosey, so it cannot be
# waited on here -- restarting MoseyApp is what triggers it. Verification happens at the end.

# restart MoseyApp only. Do NOT force-stop ShareLive: its ProtocolX suspendGuard lives in
# the app process, and killing it makes the next resume fail (suspendGuard is null).
am force-stop com.google.android.mosey >/dev/null 2>&1
sleep 1
sleep 1
# NO_OPEN=1 (used by the low-power watcher) keeps S互传 in background
if [ "${NO_OPEN:-0}" != "1" ]; then
  for i in 1 2 3; do am start -n com.samsung.android.app.sharelive/.presentation.main.MainActivity >/dev/null 2>&1 9>&- && break; sleep 2; done
fi
# verify the radio actually came back
i=0
while [ $i -lt 15 ]; do
  ls /sys/class/net 2>/dev/null | grep -q wonder0 && break
  sleep 1; i=$((i+1))
done
if ls /sys/class/net 2>/dev/null | grep -q wonder0; then
  log "wonder0 up"
else
  log "WARN: wonder0 missing after restart -- mosey never started"
fi
log "done, mosey_server pid=$(pidof mosey_server)"