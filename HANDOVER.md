# 交接文档 · Samsung AirDrop (Mosey) Enabler

> 面向接手者的完整说明：这套东西是什么、现在是什么状态、每个脚本在干什么、坏了怎么修、还能往哪走。
>
> 当前版本：**v1.14（versionCode 15）** · 作者 **DSH & Censon** · 仓库 <https://github.com/Bifferent/Bifferent-oneui-airdrop>

---

## 1. 一句话概述

在**不解 BL** 的国行 Galaxy S24 Ultra（SM-S9280 / OneUI 8.5 / CHC 固件）上，通过**临时 KernelSU（late-load）+ 一个 KSU 模块**，把被国行裁掉的 Google mosey 协议栈补回来，让 S互传 具备「与 Apple 设备分享」（AirDrop 互通）能力。

已实测可用：与 iPhone 双向发现 + 双向收发；与 Mac 的互通受 Mac 侧 Wi-Fi 关联状态影响（见 §7）。

---

## 2. 当前状态快照

| 项目 | 值 |
|---|---|
| 模块版本 | v1.15 / versionCode 16 |
| 设备路径 | `/data/adb/modules/mosey_airdrop_s9280` |
| 测试机型 | SM-S9280，OneUI 8.5，CHC `S9280ZCS6DZH3` |
| 对照固件 | 港版 OZS `S9280ZHS6DZH3` |
| Root 方式 | 临时 KernelSU late-load（重启即失效，需重新注入） |
| 关键接口 | `wonder0` / `wondertap0`（AWDL，信道 149） |
| 传输速度 | 约 2.7–3.0 MB/s（22–24 Mbps），瓶颈在 mosey userspace |
| 已验证可用 | iPhone（iOS 26/27）双向收发 |
| 已知受限 | iOS 15 设备不兼容；macOS 侧需 Wi-Fi 关联正常；Live Photo 不支持 |

---

## 3. 目录结构

```
oneui-airdrop/
├── README.md              对外说明（原理、根因链、安装、限制、FAQ）
├── HANDOVER.md            本文档（交接用）
├── LICENSE / .gitignore
├── module/                KSU 模块（只含脚本，二进制需自行提取）
│   ├── module.prop        id / version / author
│   ├── META-INF/          KSU 安装元数据
│   ├── mount.sh           overlayfs 挂载 8 处 + SELinux 标签
│   ├── post-fs-data.sh    开机挂载 + apex 缓存刷新 + 清 ShareLive 缓存
│   ├── service.sh         主流程：sepolicy、HAL、回退、权限、软重启、守护
│   ├── action.sh          KSU「执行」按钮：只重启 HAL + MoseyApp
│   ├── watch_visibility.sh 可见性监听 + 缓存兜底清理
│   ├── sepolicy.rule      permissive mosey_server 等
│   ├── nearby_components.txt GMS Nearby 组件白名单
│   └── system/            运行时挂载源（二进制需自行填充）
├── scripts/
│   ├── extract_from_firmware.sh  从 AP tar.md5 提取 mosey 文件
│   ├── build_module.sh           组装模块 zip
│   ├── lpunpack.py / sparse2img.py  分区解包
│   └── measure_throughput.sh     测量 wonder0 吞吐
├── docs/screenshots/
└── dist/mosey_airdrop_s9280.zip   本地构建产物（.gitignore 排除）
```

---

## 4. 工作原理（链路）

```
S互传 ShareLive（港版 sepGlobal）
   └─ GMS Nearby Sharing
        └─ MoseyApp（com.google.android.mosey，Quick Share extension）
             └─ IMoseyService（AIDL HAL，/vendor/bin/mosey_server）
                  └─ libmosey_daemon_ffi.so
                       └─ wonder0 / wondertap0（Wi-Fi 802.11 帧注入，ch149）
                            └─ Apple 设备（AWDL）
```

国行固件只删了 userspace 文件，内核驱动 `wonder.ko` 与 SELinux 策略都保留 —— 这是方案成立的前提。

---

## 5. 开机流程（每次临时 Root 后自动执行）

| 顺序 | 动作 | 脚本 |
|---|---|---|
| 1 | 挂载 8 处 overlay（vendor / system_ext / system / product），设 SELinux 标签 | `post-fs-data.sh` → `mount.sh` |
| 2 | 删 ShareLive 解析缓存条目 | `post-fs-data.sh` |
| 3 | 等 boot_completed，再次挂载兜底 | `service.sh` |
| 4 | `touch /apex/apex-info-list.xml` 让 servicemanager 重读 VINTF | `service.sh` |
| 5 | `ksud sepolicy apply` | `service.sh` |
| 6 | **强杀并重启一个干净的 `mosey_server`** | `service.sh` |
| 7 | 回退 MoseyApp / ShareLive 到系统版本（防商店更新） | `service.sh` |
| 8 | 授予 MoseyApp 运行时权限、启用 GMS Nearby 组件、加 Doze 白名单 | `service.sh` |
| 9 | 需要时触发一次 `ksud soft-reboot`（让 PMS 收录 MoseyApp） | `service.sh` |
| 10 | 启动常驻清理循环（每 30 秒清 ShareLive 缓存） | `service.sh` |
| 11 | 启动 visibility watcher（含缓存兜底清理） | `service.sh` |

并发保护：`service.sh` 与 `action.sh` 共用 BusyBox `flock` 文件锁 `/data/adb/mosey_service.flock`，长驻子进程均以 `9>&-` 关闭锁 fd，避免锁被后台任务长期占用。

---

## 6. 关键设计决策（含踩坑结论）

| 决策 | 原因 |
|---|---|
| 不用 MMRS 挂载 | 本机 MMRS 无法对 `/vendor`、`/system_ext` 建 tmpfs，模块自行 overlayfs |
| 必须换港版 ShareLive | 国行分支 `sepChinaPublic` 硬编码 `nearbyShareSupported=false` |
| 必须删 `cn.google.services` | 否则 GMS 直接关闭 Nearby Sharing，MoseyApp 不被拉起 |
| `permissive mosey_server` | 国行 vendor 策略缺精度规则，daemon 启动时报 EACCES |
| **不 force-stop S互传** | `suspendGuard` 是 ShareLive 进程内对象，强杀会让下次 resume 永久失败 |
| **每次启动新 HAL** | 旧 `mosey_server` 可能存活但 radio 任务已死，导致 `wonder0` 永不重建 |
| 常驻清 ShareLive 缓存 | 缓存残留会让未 Root 启动时 PMS 用港版解析结果解释国行 APK → 闪退 |

---

## 7. 排障手册（症状 → 原因 → 处置）

### 7.1 未 Root 状态 S互传 一开就闪退 / 变成「快速分享」

- **现象**：`Failed to parse XML configuration from preferences` / `Unexpected start tag`
- **原因**：PMS 解析缓存 `/data/system/package_cache/ShareLive-*` 残留港版结果
- **处置**：
  ```sh
  rm -f /data/system/package_cache/*/ShareLive-*
  # 然后硬重启
  ```
- **已防护**：v1.12+ 常驻循环 + watcher 兜底，正常不会再发生

### 7.2 发现不了 Apple 设备（iPhone 也看不到）

- 先确认 `wonder0` 是否存在：
  ```sh
  ls /sys/class/net | grep wonder
  ```
- 不存在 → HAL 处于僵尸状态：点模块 **action**；仍无效则杀进程重启：
  ```sh
  pkill -x mosey_server
  sh /data/adb/modules/mosey_airdrop_s9280/service.sh --locked
  ```
- 存在但仍发现不了 → 检查 VPN（§7.4）与可见性（§7.5）

### 7.3 发送失败 / 只能被 Apple 发现

- **原因**：ShareLive ProtocolX 处于 suspended 且 guard 丢失（`suspendGuard is null`）
- **处置**：在 UI 里做一次 **联系人 → 任何人** 的切换（同一进程内重建 guard），再回接收页
- **禁止**：不要用 `force-stop` S互传 来"重启"，那会销毁 guard

### 7.4 开 VPN 后完全发现不了

- 三星开 VPN → 发送页发现不了 Apple；iPhone 开 VPN → 影响它被三星发现；Mac 开 VPN 无影响
- 处置：关手机端 VPN，或放行局域网 / 排除 `com.google.android.mosey`、`com.google.android.gms`、`com.samsung.android.app.sharelive`

### 7.5 「任何人（10 分钟）」过期后切回没反应

- 10 分钟到期会自动降级，再次切回时 ProtocolX 可能 resume 失败
- 处置：watcher 会记录；手动切 **联系人 → 任何人** 一次即可
- 长期建议：把对方 Apple ID 加入联系人，用「联系人」模式（不过期）

### 7.6 Mac 不能被三星发现（iPhone 正常）

- **原因**：macOS Wi-Fi 关联状态损坏 —— `networksetup -getairportnetwork en0` 显示"未关联"但 `en0` 仍有 IP，此时 AWDL 会起来但 `sharingd` 不注册 `_airdrop._tcp`
- **处置**：系统设置 → 网络 → Wi-Fi → **忘记此网络** → 重新加入；必要时 `sudo killall sharingd`
- **验证**：`dns-sd -B _airdrop._tcp` 能看到本机记录即恢复

### 7.7 切页后列表恢复慢

- 切「接收/发送」会触发 `suspendProtocolX` → `resumeProtocolX`，radio 为 `AsNeeded`，整体重建约 2 秒，GMS 重新扫描需 10–30 秒
- 属固有行为，建议停留在同一页面

---

## 8. 版本历史

| 版本 | 关键改动 |
|---|---|
| v1.0 | 首版：overlay 挂载 + HAL 启动 + 权限授予 |
| v1.2 | 模块 id 与目录名对齐；新增 action.sh |
| v1.3 | 低功耗 watcher（10s mtime 轮询）；静默重启 |
| v1.5 | MoseyApp 加入 Doze 白名单；文档补 VPN 矩阵 |
| v1.6 | 单实例锁、回退重试、进程去重 |
| v1.7 | `pkill -x` 精确杀进程 |
| v1.8 | 原子 mkdir 锁 + PID 存活判断 |
| v1.9 | 改用 BusyBox flock 文件锁 |
| v1.11 | 锁路径改 `.flock`；子进程关闭锁 fd |
| v1.12 | Root 期间常驻清 ShareLive 缓存 |
| v1.13 | **每次强制重启 HAL**；action 不再强杀 S互传 |
| v1.14 | watcher 增加缓存兜底清理 |
| **v1.15** | **修掉三处静默失败**：① 旧的 `busybox flock -n FILE sh $0` 把锁 fd 继承给 mosey_server/watcher/常驻循环，锁永不释放，**12-02 起每次点 action 都 rc=1 且一行日志都不写**（死锁按钮），改为 mkdir+PID 锁；② `ksud sepolicy apply` 与 `mount.sh` 的失败现在会真报错（原来无条件写 applied）；③ HAL 重启后等 `wonder0` 再判定结果，并把 S互传 也加入 Doze 白名单（suspendGuard 是进程内对象，进程一死就废） |

---

## 9. 构建与重新打包

```sh
# 1) 从港版固件提取 mosey 文件到 payload
./scripts/extract_from_firmware.sh /path/to/AP_*.tar.md5 out

# 2) 组装模块
./scripts/build_module.sh out/payload dist
# -> dist/mosey_airdrop_s9280.zip
```

> 仓库**不含** Samsung/Google 二进制，需自行从合法持有的固件提取。

---

## 10. 回退

1. KSU 管理器禁用/删除模块 → 重启；
2. Galaxy Store 把 S互传 更新回国行版（或 `pm uninstall-system-updates com.samsung.android.app.sharelive`）；
3. 重启后 overlay 消失，系统回到原厂状态；
4. 若曾清缓存，无需额外处理。

---

## 11. 待办与可改进项

1. **HAL 健康检查**：目前靠"每次重启都换新 HAL"规避僵尸进程，可在 action 里加 `wonder0` 存在性检查后决定是否重启；
2. **软重启后守护进程存活**：soft-reboot 可能杀掉 shell 子进程，可考虑用 init 服务托管清理循环；
3. **macOS 兼容性**：目前依赖 Mac 侧 Wi-Fi 关联健康，无法从手机端修复；
4. **Live Photo**：上游 mosey/ShareLive 不支持，需等三星/Google 更新；
5. **速度**：受限于 mosey userspace 实现（约 22–24 Mbps），无模块级优化空间；
6. **新固件替换 `mosey_server`**：如后续三星固件更新了 HAL，可只替换 `module/system/vendor/bin/mosey_server` 并重打包。

---

## 12. 常用命令速查

```sh
# 状态
ls /sys/class/net | grep wonder        # AWDL 接口是否在
pidof mosey_server                     # HAL 进程
service list | grep -i mosey           # HAL 是否注册
tail -20 /data/adb/mosey_boot.log      # 模块日志

# 操作
sh /data/adb/modules/mosey_airdrop_s9280/action.sh          # 重启分享栈（安全）
pkill -x mosey_server && sh /data/adb/modules/mosey_airdrop_s9280/service.sh --locked
/data/adb/ksud soft-reboot                                  # 框架软重启

# 诊断
logcat -b all -d | grep mosey_daemon | tail -20
logcat -b all -d | grep -E "suspendGuard|cannot resume"
logcat -b all -d | grep -oE "New peer at [0-9a-f:]{17}" | sort -u
```

---

## 13. 凭证与外部依赖

- 仓库：<https://github.com/Bifferent/Bifferent-oneui-airdrop>（SSH key 已配置于本机）
- 遥测/账号：无
- 第三方依赖：KernelSU（含 BusyBox）、Google Play 服务、Samsung ShareLive 港版 APK、mosey 二进制（来自固件）
