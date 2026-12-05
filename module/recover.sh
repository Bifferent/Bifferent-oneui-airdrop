#!/system/bin/sh
# 冷重置分享栈：把 ShareLive 的 ProtocolX 状态机从"卡在 suspend"里拉出来。
# 已验证：仅对"发送失败/guard 丢失"这类进程内状态问题有效；对 mosey HAL 未起无效（用 action.sh）。
M=/data/adb/modules/mosey_airdrop_s9280
SL=com.samsung.android.app.sharelive
LOG=/data/adb/mosey_boot.log
log() { echo "[$(date '+%m-%d %H:%M:%S')] [recover] $*" >> "$LOG"; }

log "backup app data -> /data/local/tmp/sharelive_bak"
mkdir -p /data/local/tmp/sharelive_bak
cp -a /data/data/$SL/shared_prefs /data/data/$SL/files /data/data/$SL/databases /data/local/tmp/sharelive_bak/ 2>/dev/null

log "clearing ShareLive app data (pairing/settings will reset)"
am force-stop $SL >/dev/null 2>&1
pm clear $SL >/dev/null 2>&1

log "soft-reboot framework (KernelSU late-load root survives)"
nohup /data/adb/ksud soft-reboot >/dev/null 2>&1 &

log "done; after reboot re-enable 谁可以与您分享 -> 任何人"
