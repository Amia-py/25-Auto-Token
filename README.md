# 25-Auto-Token

> **25 点，Nightcord 见。**

每天替你签到。适合家长管得严、不是每天都能碰到电脑的人。

## 为什么叫 25 点

「25 点，Nightcord 见。」来自《世界计划 多彩舞台！feat. 初音未来》——四个在深夜语音工具 Nightcord 上写歌的人。

其中，**朝比奈真冬**是所有人眼里的优等生：成绩好、脾气好、从不让人担心。但母亲一直要求她做个「好孩子」，替她安排好一切，也一点点拿走了她自己想要的东西。她不敢说不，甚至慢慢不知道自己想要什么。Nightcord 是她好不容易找到的容身之处。

（[25 点，Nightcord 见。官方角色页](https://pjsekai.sega.jp/character/unite05/index.html) / [朝比奈真冬](https://pjsekai.sega.jp/character/unite05/mafuyu/index.html)）

这个项目就是给这样的同学准备的。

家长管得严，电脑不是每天都能碰；但后端的签到、额度、连续天数不会等你。于是把这件事交给凌晨的脚本：**你不在的时候，它替你去 25 点报到。** 等你终于能坐到电脑前，积分已经安静地躺在那里了。

> 不是鼓励熬夜。是希望有一天，你不需要再靠 25 点才能做自己。

## 它解决什么

- **每天自动签到**：遍历所有已接入后端（当前 11 个），能签的签、已签的跳过（**幂等**）；没有签到接口的后端记 `n/a`，不会误报失败。
- **两个时段**：01:00（25 点档）+ 09:55（早晨档，RTC 唤醒）。
- **签完就断电**：这台机器满电只能撑 30-50 分钟，所以 09:55 唤醒、约 1 分钟签完、没人用就关机——一天只掉几个百分点。
- **不依赖 Agent 对话**：纯 HTTP 调用，不需要打开任何客户端界面。
- **结果留痕**：每次签到写入 `checkin-log.jsonl`，失败原因可查。

## 工作方式

```text
计划任务 / 开机
      |
      v
run-checkin.ps1 -- 确保 Mizuki-Router :8899 在线
      |
      v
auto-checkin.py -- 遍历后端
      |-- qoder / workbuddy / trae / codearts / autoclaw ... 子脚本
      v
checkin-log.jsonl + boot-checkin.log
```

## 快速开始

**环境**：Windows 10/11、Python 3.11、Node.js（部分 `checkin-*.cjs` 子脚本）、PowerShell 5.1+。

1. **准备凭据**：本项目不自带凭据，读取 `..\Mizuki-Router\backends\`。先按 [Mizuki-Router](https://github.com/Amia-py/Mizuki-Router) 的说明把后端接好。
2. **手动跑一次**：

   ```powershell
   cd D:\KaiFa\wb-proxy\25-Auto-Token
   D:\Python311\python.exe auto-checkin.py
   ```

3. **注册计划任务**（管理员，一次注册全部六个任务并打开唤醒定时器）：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\apply-schedule-fix.ps1
   ```

   也可以直接双击 `install-tasks.cmd` 自动提权。本机任务 XML 不入库。

> 任务名、`D:\Python311` 与项目路径按作者本机写死；换机器需先改脚本里的绝对路径。

## 签到时间

| 计划任务 | 时间 | 说明 |
| --- | --- | --- |
| `25-Auto-Token-WakeAndCheckin` | **09:55** | 主档。`WakeToRun` 从关机状态唤醒，签完自动断电 |
| `25-Auto-Token-Checkin-0100` | 01:00（25 点档） | 机器恰好开着才跑；不做开机补跑 |
| `25-Auto-Token-Boot` | 开机 + 2 分钟 | SYSTEM 主体，无人登录也跑；冷启动 / 断电后的兜底 |
| `25-Auto-Token-AfterLogon` | 登录 + 6 分钟 | 用户主体补签：当天还有 `pending` 后端时才真正跑 |
| `25-Auto-Token-PowerOffAfterCheckin` | 10:00 起每 2 分钟（至 10:20） | SYSTEM 兜底断电：当天签完、在电池上、无人登录才关 |
| `25-Auto-Token-PowerOffWhenIdle` | 10:00 起每 2 分钟（至 10:20） | 用户兜底断电：本机空密码自动登录，改看键鼠空闲 |

> `01:00` 就是 25 点。这个档位专门留给白天碰不到电脑的人。
>
> 这台机器的账号是**空密码**，开机自动登录，所以 SYSTEM 任务永远看到「有交互用户」——12-13 早晨就是这么一直开到 10:10 的。用户实例用 `GetLastInputInfo` 看真实空闲：自动登录不产生输入，开机后一直没人碰过时，空闲分钟数≈开机时长，安静满 5 分钟就关；平时则要求空闲满 10 分钟。真有人在用就不会关机。
>
> 日锁（`boot check-in done ... transient=0 pending=0`）把「干净跑完」定义为：没有瞬时失败，也没有待补签后端。CodeArts 的临时凭据只能在已登录的用户会话里续期，SYSTEM 档只能记 `pending`，剩下的交给登录补签任务——所以早上第一次登录后，它会把 CodeArts 补上，其他后端因幂等直接 `done`。

### 为什么是 09:55 唤醒，签完就关

这台机器满电只能撑 30-50 分钟。旧方案 09:55 唤醒、10:30 才关机，要连续供电 35 分钟——经常在关机前就没电，第二天自然也不会被叫醒（12-08 到 12-11 连续四天空白就是这么来的）。

现在的链条是：

```text
09:55  RTC 唤醒（cold boot）
09:57  SYSTEM 任务补跑签到（约 1 分钟；DNS 不通就先切公网 DNS）
       若有人登录：6 分钟后用户任务补签 CodeArts 等只能在用户会话里续期的后端
10:00  兜底断电任务开始值守（每 2 分钟）
       空密码自动登录时：开机后一直没人碰过，安静满 4 分钟就关机
       关机后零耗电，第二天的闹钟照常响
```

从开机到关机通常 5-7 分钟，最晚不超过 10 分钟，电池一天只掉几个百分点。

### 电源与唤醒的四个前提

1. **允许使用唤醒定时器**必须打开（`powercfg /q SCHEME_CURRENT SUB_SLEEP RTCWAKE` 应为 `0x00000001`）。这台机器上原来是关的，`WakeToRun` 形同虚设。`apply-schedule-fix.ps1` 会打开它。
2. **任务要在电池上能跑**。旧的关机任务设了 `DisallowStartIfOnBatteries=true`，电池供电时根本不启动——这也是「签完了却没关机」的原因。
3. **关机前别把电耗光**。签到脚本在电量低于 10% 时会直接跳过并关机，避免中途硬断电丢掉日志。
4. **自动登录不等于有人在用**。本机账号 `1` 是空密码，开机自动登录；SYSTEM 任务看到的“交互用户”永远存在，所以另设用户身份的断电任务：开机后一直没人碰过就按“空闲≈开机时长”判断，平时才用 10 分钟阈值。

> 机器必须是**关机**或**休眠**状态，闹钟才会被挂上；如果只是合盖睡眠（S0 待机），一晚上就能把电漏光。

### DNS 兜底与 10 分钟预算

早晨唤醒后，路由器 DNS 常常几十秒到几分钟不响应。12-13 就是这样：09:57 起所有后端 `getaddrinfo failed`，直到十点后才恢复。

现在的处理顺序：

1. 系统 DNS 先等 20 秒；
2. 仍不通就把活动网卡临时切到 `223.5.5.5` / `119.29.29.29`，并清空 DNS 缓存；
3. 签到结束（无论成败）立刻还原成原配置——DHCP 或原来的静态地址都记在 `.dns-fallback.json` 里。中途崩溃的话，下一次运行或兜底断电任务会先还原。

时间预算按**开机时刻 + 10 分钟**倒推：给关机留 75 秒（`shutdown /t 20` 倒计时）。DNS 最多等 150 秒，每轮签到至少剩 90 秒才开跑；`auto-checkin.py` 内部也会在剩余不足 60 秒时停止后续后端并记 `pending`，重试间隔随剩余时间自动缩短。

```text
09:55:12  开机
09:57:12  Boot 任务开始
09:57:32  系统 DNS 仍不通 -> 切公网 DNS
09:57:40  解析恢复，开始签到
09:58:30  签到结束 -> 还原 DNS；自动登录着，SYSTEM 不关，交给用户实例
10:00:00  兜底断电任务：空闲≈开机时长且已满 4 分钟 -> 关机倒计时
10:00:20  断电（开机后 5 分 08 秒）
```

## 文件

| 文件 | 作用 |
| --- | --- |
| `auto-checkin.py` | 主入口，遍历所有后端签到 |
| `run-checkin.ps1` | 包装：跨会话锁 → 等网络（必要时切公网 DNS）→ 确保 router 活着 → 跑签到 → 记日志 → `-AutoPowerOff` 时断电 |
| `checkin-common.ps1` | 共用函数：日志、电池、空闲时间、断电窗口、文件锁、DNS 兜底 |
| `power-off-after-checkin.ps1` | 兜底断电（SYSTEM + 用户两个实例，10:00-10:20 每 2 分钟重试） |
| `apply-schedule-fix.ps1` | 一次性注册/修复全部计划任务并打开唤醒定时器（管理员） |
| `install-tasks.cmd` | 双击提权运行 `apply-schedule-fix.ps1` |
| `refresh-trae-auth.cjs` | 无界面续期 Trae CN（ExchangeToken + 回写客户端 storage.json） |
| `checkin-*.cjs` | 各后端签到子脚本 |
| `checkin-log.jsonl` / `boot-checkin.log` | 运行时日志（不入库） |

## 跨目录依赖

本项目**不自带凭据**，运行时跨目录引用反代项目的资源：

- 凭据：`..\Mizuki-Router\backends\`（各后端 token/key）
- 反代 router：`..\Mizuki-Router\router.cjs`（签到前确保 `:8899` 活着）
- 共用脚本：`..\Mizuki-Lab\codearts-creds-json.py`

改凭据只需改反代那边，本项目自动生效。完整的接口、启动顺序与排障见 [INTEGRATION.md](INTEGRATION.md)。

> `Mizuki-Lab` 是作者本机的私有研发目录，**不随仓库发布**。克隆本项目后若没有它，CodeArts 签到会安全跳过，其余后端不受影响。

## WorkBuddy 登录

签到优先读取 `..\Mizuki-Router\backends\workbuddy-cn-browser.json`，其次才是旧的 `wb-codex-proxy-dist\token.json`。

账号切换或 token 过期时，运行：

```powershell
D:\Python311\python.exe D:\KaiFa\wb-proxy\Mizuki-Router\scripts\workbuddy-login.py
```

浏览器登录完成后 token 自动落盘，签到与反代同时生效，无需改脚本；token 临近过期会用 refresh token 自动续期。

## 已知问题

- **Trae CN 会自动续期**：`refresh-trae-auth.cjs` 直接读客户端的 `storage.json`（固定编码 + 设备密钥都能解开），在到期前 24 小时内调 `ExchangeToken` 换新 token。refresh token 每次都会轮换，脚本会把新值**写回客户端**，所以下次打开 Trae 仍是登录状态。只在客户端未运行时执行；客户端跑着时用现有 token 签，等它自己续。
- **Trae CN 仍需偶尔登录一次**：refresh token 本身有 6 个月有效期（当前到 2027-06-10），过期后必须重新扫码。
- **CodeArts 凭据**：临时 AK/SK 只有约 2 小时寿命，靠客户端进程里的 refresh token 续。SYSTEM 任务拿不到用户的 DPAPI 密钥，所以**只有已登录的桌面会话能续**；无人登录时记 `pending`，不再白拉起一个无窗口实例（那正是 12-06 起连续六天续期失败的原因）。
- **Qoder 客户端升级**：`runtime-info.exe` 在 `.qoder-versions\<版本>\` 下，版本号会变；脚本按版本号自动取最新的，找不到时记 `runtime-info.exe not found`。
- **ZCode**：签到 feed 可用，但目前没有可领取的计划；模型 token 需要 GUI 重新登录。
- **qwenwork 系列**：没有签到接口，脚本记 `n/a`；其聊天 token 由反代那边维护。
- **SYSTEM 任务的自愈边界**：开机任务以 SYSTEM 运行，没有桌面会话；CodeArts 这类依赖用户凭据库的后端在无人登录时只能 `pending`。`25-Auto-Token-AfterLogon` 会在有人登录 6 分钟后自动补签，其余后端幂等跳过。

## 安全与边界

- 本项目不存凭据；token / key 都在 `..\Mizuki-Router\backends\`，**不入库**。
- `checkin-log.jsonl`、`boot-checkin.log`、`__pycache__/`、本机任务 XML 已被 `.gitignore` 排除；日志含账号活动，别提交。
- 自动化签到可能触及平台条款；请只用于自己的账号，并自行确认风险。

## 姊妹项目

| 项目 | 用途 | 关系 |
| --- | --- | --- |
| [**Mizuki-Router**](https://github.com/Amia-py/Mizuki-Router) | 本地多后端反代路由 | 白天把能力接起来 |
| **25-Auto-Token**（本项目） | 全后端每日自动签到（含 01:00 的 25 点档） | 夜里把额度续上 |
| **Mizuki-Lab** | 研发实验与逆向工具集（**不公开**） | 提供签名 / WASM / 刷新脚本 |

```text
25-Auto-Token  01:00 / 09:55
      |  复用凭据、确保 router 在线
      v
Mizuki-Router :8899  <-- Codex / Claude Code
      |
   11 个后端
```

---

*25 点见。就算你不在，签到也会替你到场。*

> 非官方同人项目，与 SEGA / Colorful Palette 无关。「25 点，Nightcord 见。」及相关角色归其各自权利人所有。
