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
- **两个时段**：01:00（25 点档）+ 09:55（早晨档），错过会在下次开机补跑。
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

3. **注册计划任务**：

   ```powershell
   # 开机任务（管理员）
   powershell -ExecutionPolicy Bypass -File .\install-boot-task-admin.ps1
   ```

   `01:00` / `09:55` / `10:30` 三个任务没有一键安装脚本，需在「任务计划程序」里按下方时间表创建，动作分别指向 `run-checkin.ps1` 与 `shutdown-after-checkin.ps1`。本机任务 XML 不入库。

> 任务名、`D:\Python311` 与项目路径按作者本机写死；换机器需先改脚本里的绝对路径。

## 签到时间

| 计划任务 | 时间 | 说明 |
| --- | --- | --- |
| `25-Auto-Token-Checkin-0100` | **01:00（25 点档）** | 凌晨额外一次，错过开机补跑 |
| `25-Auto-Token-WakeAndCheckin` | 09:55 | 早晨档（BIOS 唤醒后），`WakeToRun` |
| `25-Auto-Token-Boot` | 开机时 | 未登录也跑（SYSTEM + 2 分钟延迟） |
| `25-Auto-Token-ShutdownAfterCheckin` | 10:30 | 签到流程跑完后关机（当天没跑完则不关） |

> `01:00` 就是 25 点。这个档位专门留给白天碰不到电脑的人。

## 文件

| 文件 | 作用 |
| --- | --- |
| `auto-checkin.py` | 主入口，遍历所有后端签到 |
| `run-checkin.ps1` | 包装：确保反代 router 活着 → 跑签到 → 记日志 |
| `boot-checkin.vbs` | 开机任务静默启动（无窗口） |
| `install-boot-task-admin.ps1` | 注册开机任务（管理员） |
| `install-boot-checkin.cmd` | 双击提权安装开机任务 |
| `shutdown-after-checkin.ps1` | 签完关机（带安全检查） |
| `sleep-after-checkin.ps1` | 签完睡眠（S3，保留 WOL） |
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

- **CodeArts 凭据**：过期时脚本会自动拉起 CodeArts 客户端刷新，再重试；若仍 401 则本次跳过。
- **ZCode**：签到 feed 可用，但目前没有可领取的计划；模型 token 需要 GUI 重新登录。
- **qwenwork 系列**：没有签到接口，脚本记 `n/a`；其聊天 token 由反代那边维护。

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
