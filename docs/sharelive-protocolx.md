# ShareLive (HK sepGlobal, ZHS6DZH3) 协议状态机 · 静态分析

对象：`20261205-1321-airdrop-diag/apk/ShareLive.apk`（39,157,598 B，classes.dex 10.7 MB + classes2.dex 4.3 MB）
工具：androguard 4.1.4（venv `/tmp/ag`，纯 Python，本机**没有 JRE**，apktool 用不了）
产出：`/tmp/sl2.txt`（字符串 xref 全表）、`/tmp/sl4.txt`（相关方法体）

## 1. ProtocolX 状态机的全部日志字符串（带 xref，来自 classes.dex）

| 字符串 | 含义 |
|---|---|
| `[ discoveryShareTarget unregisterSendSurface ] skip resumeProtocolX : foreground = ` | **发送面注销时，若不在前台就跳过 resume** |
| `NS [ resumeProtocolX ] success, -------------close guard suspendGuard = ` | **resume 成功即关闭 guard** |
| `NS [ handleOnUnsuspended ] clearing suspendGuard = ` | unsuspend 回调再清一次 guard |
| `NS [ resumeProtocolX ] suspendGuard is null, cannot resume` | 我们现场反复看到的那行 |
| `NS [ getProtocolXSuspendedType ] suspendGuard is null after wait 1500ms, skipping` | 等 1500 ms 拿不到 guard 就放弃 |
| `NS [ resumeProtocolX ] still requesting after wait 1500ms, skipping` | 同上 |
| `NS [ resumeProtocolX ] timed out waiting for suspend, skipping` | suspend 超时也会丢掉这一次机会 |
| `NS [ resumeProtocolX ] requested with existing guard : currentState = ` | 现场那行 "requested with existing guard" |
| `[NearbyShareSourceImpl] resumeProtocolX failed: suspendGuard=` / `success: suspendGuard=` | 成败两支 |
| `cloudDownloadWorker is running, skip resumeProtocolX` | 另一个会跳过 resume 的前置条件 |
| `NS [ suspendProtocolX ] requested : currentState = ` / `state = ` / `emitter disposed` | suspend 侧 |

## 2. 结论：guard 是一次性令牌，只有一条"复活"路径

生命周期（由字符串与 `Lem/z;.run()` 反推）：

```
suspendProtocolX  -> 创建 / 保存 suspendGuard（唯一入口）
resumeProtocolX   -> 消费 guard，成功后 close guard（置 null）
handleOnUnsuspended -> 再 clearing suspendGuard 一次
```

破坏点有三个，任意一个命中都会让下一次 resume 拿到 null：

1. **发送面在非前台注销**（`unregisterSendSurface` 且 `foreground=false`）→ 直接 skip resume，这一次 guard 白丢；
2. **resume 超时**（1500 ms 两条）→ 放弃且不保留 guard；
3. **suspend 超时**（`timed out waiting for suspend`）→ guard 没建起来就进入"以为已挂起"的状态。

这就解释了现场的不对称：**接收不需要跨前台**（对端发起，进程里没有前台切换），**发送必须先跳到文件选择器 / 别的 App**，正好踩中第 1 条 —— 于是"能收不能发"。等到回前台再点发送，走的是 `resumeProtocolX`，guard 已经是 null，`cannot resume` 复读机。

冷启动也救不回来：进程新建时没有 guard，而代码里没有"冷启动走 start 而不是 resume"的分支（全量 logcat 里 `startProtocolX` 出现 0 次）；`start` 只在真正发生一次完整 suspend 后由内部状态机触发。

## 3. 实用结论

- **发送时别让 S互传 掉到后台**：选文件用系统分享面板直接选（不要先进"文件管理"再回来）；
- 真要跨 App 选文件：选完立刻回 S互传，**同一屏内**再点发送，不要切页；
- 已经卡成 `cannot resume` 时，唯一干净的重建是让状态机走一次完整的 suspend→resume：UI 里切 **联系人 → 任何人**（且必须在前台完成）；
- 模块侧能做的只是别让进程被杀（v1.15 已把 S互传 加入 Doze 白名单），guard 本身无法从外部注入。

## 4. 还没做的

固件版本对比需要第二份 build。本机确认无固件：
- `/Volumes` 只有 Macintosh HD / Recovery / TM 快照，外置盘未挂载；
- `diskutil list` 只有内置盘和 disk image；
- `AP_*.tar` / `super.img*` / `*DZH3*` 在 ~/Downloads、~/Desktop、/tmp、$HOME 下均为 0 命中；
- `s9280/` 只有 87 MB 旧脚手架（module + refs-mmrs），没有分区镜像。

s9280/PLAN.md 记录的实体在 **`/Volumes/SAMSUNG/Android/Samsung FW/`**（港版 AP 16,439,664,763 B / 国行 AP 17,500,590,203 B）。插上那块盘即可按原计划的 offset 直抽路径取 ShareLive.apk，无需解整包。


---

# 固件对比结果（2026-12-05，外置盘 SM-S9280 双包）

## 提取链（国行 CHC）

```
AP_S9280ZCS6DZH3...tar.md5            17,500,590,203 B
  └─ super.img.lz4  @0x5E3D700 (98,801,664)  10,803,496,486 B
       └─ sparse v1.0, blk=4096, blocks=3,174,400 -> raw 13,002,342,400 B
            └─ 02_lpunpack.py -> system.img  9,344,008,192 B  (7 个逻辑分区)
                 └─ fsck.erofs --path=/system/priv-app/ShareLive
                      └─ ShareLive.apk  36,070,962 B
```

注意：Samsung 的 `super.img.lz4` 解压后是 **Android sparse**（magic `3AFF26ED`），必须先 `02_unsparse.py` 再 `02_lpunpack.py`，直接喂 lpunpack 会报 `bad geometry magic 0x00000000 @ 4096`。

## 两个 build 的对照

| 项 | 港版 OZS | 国行 CHC |
|---|---|---|
| ShareLive.apk | 39,157,598 B | 36,070,962 B |
| versionName | **13.8.52.3** | **13.8.52.3** |
| versionCode | 1385203205 | 1385203214 |
| dex 数 | 2 | 2 |
| `NS [ ... ]` 日志字符串 | **58** | **58** |
| `resumeProtocolX` 出现 | 14 | 14 |
| `suspendProtocolX` 出现 | 16 | 16 |
| `startProtocolX` 出现 | **0** | **0** |
| `unregisterSendSurface ] skip resumeProtocolX : foreground =` | 有 | **有** |
| `suspendGuard is null, cannot resume` | 有 | **有** |
| `still requesting after wait 1500ms` | 2 | 2 |
| `timed out waiting for suspend` | 有 | **有** |
| `needResuspend` / `lastSuspendedTime` / `supportSuspendAndResume` | 有 | **有** |
| `close guard suspendGuard` | 有 | **有** |

差异集合里只剩 AndroidX Room 的内部字符串（`assertNotSuspendingTransaction` 等），与本功能无关。

## 结论：这条对比线是死路

**两边是同一个版本、同一份协议状态机代码。** 国行版不是"旧实现"，它连 `unregisterSendSurface / foreground` 和 `resumeProtocolX ... close guard` 都在。区别只在地区特性开关：

```java
"sepChinaPublic".startsWith("sepGlobal")   // 恒 false -> nearbyShareSupported=false
```

也就是说：

1. "冷启动走 resume、guard 一次性消费" **不是回归，是这一版的固有设计**；
2. 换 ShareLive 版本（同一代 ZHS6DZH3 ↔ ZCS6DZH3）**不会改善发送稳定性**；
3. 除非拿到**更老或更新**的 build（不同 versionName），否则版本对比到此为止。

因此模块层面能做且已做的只有：别让 S互传 进程被杀（v1.15 的 Doze 白名单）、别在发送时把 App 掉到后台、卡死时在前台切一次 可见性。

