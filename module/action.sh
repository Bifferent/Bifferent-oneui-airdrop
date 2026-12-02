#!/system/bin/sh
# KSU module action: restart the whole share/mosey stack.
# Use after changing "谁可以与您分享" back to 任何人 if devices are no longer discovered.
MODDIR=${0%/*}
LOG=/data/adb/mosey_boot.log
log() { echo "[$(date '+%m-%d %H:%M:%S')] [action] $*" >> "$LOG"; }
# Serialize action with service.sh using the same BusyBox lock file.
if [ "$1" != "--locked" ]; then
  exec busybox flock -n /data/adb/mosey_service.lock /system/bin/sh "$0" --locked
fi
shift


log "restarting share stack"
/data/adb/ksud sepolicy apply "$MODDIR/sepolicy.rule" >/dev/null 2>&1

# restart HAL / daemon
pkill -x mosey_server 2>/dev/null; sleep 1
nsenter -t 1 -m -- /system/bin/sh -c 'setenforce 0; (runcon u:r:mosey_server:s0 /vendor/bin/mosey_server >/data/adb/mosey_server.log 2>&1 &); sleep 1; setenforce 1'
sleep 1

# restart MoseyApp only. Do NOT force-stop ShareLive: its ProtocolX suspendGuard lives in
# the app process, and killing it makes the next resume fail (suspendGuard is null).
am force-stop com.google.android.mosey >/dev/null 2>&1
sleep 1
sleep 1
# NO_OPEN=1 (used by the low-power watcher) keeps S互传 in background
if [ "${NO_OPEN:-0}" != "1" ]; then
  for i in 1 2 3; do am start -n com.samsung.android.app.sharelive/.presentation.main.MainActivity >/dev/null 2>&1 9>&- && break; sleep 2; done
fi
log "done, mosey_server pid=$(pidof mosey_server)"