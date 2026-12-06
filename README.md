# 25-Auto-Token

> **每天签到，像在 25 点那样——那是一天之外、额外偷来的馈赠。**

25 点不存在，所以它永远是"多出来的那一次"。本项目每天自动给 11 个国产 Agent 后端签到领额度，白嫖的积分就是那根系好的蝴蝶结。

## 这是什么

全后端每日自动签到脚本。跑一次，遍历所有已接入后端，能签的签、已签的跳过（**幂等**），结果落盘留痕。

## 签到时间

| 计划任务 | 时间 | 说明 |
| --- | --- | --- |
| `25-Auto-Token-Checkin-0100` | **01:00（25 点档）** | 凌晨额外一次 |
| `25-Auto-Token-WakeAndCheckin` | 09:55 | 保留的早晨档（BIOS 唤醒后） |
| `25-Auto-Token-Boot` | 开机时 | 未登录也跑（SYSTEM） |
| `25-Auto-Token-ShutdownAfterCheckin` | 10:30 | 签到完成后关机（安全检查：当天没签成功则不关） |

> 项目名取"25 点"——一天没有 25 点，所以这多出来的一签永远是额外的。

## 文件

| 文件 | 作用 |
| --- | --- |
| `auto-checkin.py` | 主入口，遍历所有后端签到 |
| `run-checkin.ps1` | 包装：确保反代 router 活着 → 跑签到 → 记日志 |
| `boot-checkin.vbs` | 静默启动（开机任务用，无窗口） |
| `shutdown-after-checkin.ps1` | 签完关机（带安全检查） |
| `sleep-after-checkin.ps1` | 签完睡眠（S3，保留 WOL） |
| `checkin-*.cjs` | 各后端签到子脚本 |
| `checkin-log.jsonl` / `boot-checkin.log` | 签到结果日志 |

## 跨目录依赖

本项目**不自带凭据**，运行时跨目录引用反代项目的资源：

- 凭据：`..\Mizuki-Router\backends\`（各后端 token/key）
- 反代 router：`..\Mizuki-Router\router.cjs`（签到前确保 `:8899` 活着）
- 共用脚本：`..\Mizuki-Lab\codearts-creds-json.py`

改凭据只需改反代那边，本项目自动生效。

> `Mizuki-Lab` 是作者本机的私有研发目录，**不随仓库发布**。克隆本项目后若没有它，CodeArts 签到会安全跳过，其余后端不受影响。

## 手动运行

```powershell
D:\Python311\python.exe D:\KaiFa\wb-proxy\25-Auto-Token\auto-checkin.py
```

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

---

*多出来的那一次，系成蝴蝶结。*
