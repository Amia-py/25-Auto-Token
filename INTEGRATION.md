# 对接说明：25-Auto-Token × Mizuki-Router

> README 讲各自是什么；这份文档讲两者之间的线怎么接、断了怎么查。

## 0. 一句话

25-Auto-Token 不保存凭据，也不实现反代。它每天读取 `Mizuki-Router\backends\` 里的凭据，直接调用各后端签到接口；Mizuki-Router 用同一批凭据为 Codex / Claude Code 出话。

两边的分工正好对上各自那句话：25-Auto-Token 守住「**25 点，Nightcord 见**」，夜里替你到岗续额度；Mizuki-Router 负责「**解不开的心结，就系成蝴蝶结吧**」，白天把续好的额度接成一个能用的入口。这份文档讲的就是这两句话之间那几根线。

**签到不经过 router 的 HTTP。** `run-checkin.ps1` 会顺手确保 `:8899` 在线，但那只是为了让反代同时可用；即使 router 没起来，只要凭据文件在，签到仍能完成。

## 1. 拓扑

```text
[计划任务 / 开机]
        |
        v
25-Auto-Token\run-checkin.ps1
        |-- GET http://127.0.0.1:8899/health
        |      └─ 不在就启动 Mizuki-Router\router.cjs
        |
        |-- python auto-checkin.py
        |      |-- 读 Mizuki-Router\backends\*.json
        |      |-- 直接调各后端签到 API
        |      |-- WorkBuddy 临近过期时 refresh，写回 browser.json
        |      └─ 追加 checkin-log.jsonl
        v
Mizuki-Router :8899  <-- Codex / Claude Code
        |-- 每次请求重新读 token 文件（file / browserState）
        └─ 11 个启用后端
```

## 2. 路径契约

| 路径 | 归属 | 用途 |
| --- | --- | --- |
| `D:\KaiFa\wb-proxy\Mizuki-Router\router-config.json` | Router | 端口、后端、虚拟模型 |
| `D:\KaiFa\wb-proxy\Mizuki-Router\router.cjs` | Router | 反代入口 |
| `D:\KaiFa\wb-proxy\Mizuki-Router\backends\` | Router | **共享凭据目录**（`*.json` 已被 gitignore，适配器代码照常入库） |
| `D:\KaiFa\wb-proxy\Mizuki-Router\backends\codearts-adapter.js` | Router | CodeArts 签名适配器（签到复用） |
| `D:\KaiFa\wb-proxy\Mizuki-Router\scripts\workbuddy-login.py` | Router | WorkBuddy 浏览器登录 |
| `D:\KaiFa\wb-proxy\25-Auto-Token\auto-checkin.py` | 签到 | 主入口 |
| `D:\KaiFa\wb-proxy\25-Auto-Token\run-checkin.ps1` | 签到 | 包装：跨会话锁 → 等网络（系统 DNS 20 秒不通就临时切公网 DNS）→ 确保 router 在线 → 跑签到 → 记日志 → 可选断电 |
| `D:\KaiFa\wb-proxy\25-Auto-Token\checkin-common.ps1` | 签到 | 共用函数（日志 / 电池 / 空闲时间 / 断电窗口 / 文件锁） |
| `D:\KaiFa\wb-proxy\25-Auto-Token\power-off-after-checkin.ps1` | 签到 | 兜底断电（SYSTEM + 用户两个实例，10:00-10:20 每 2 分钟） |
| `D:\KaiFa\wb-proxy\25-Auto-Token\apply-schedule-fix.ps1` | 签到 | 一次性注册/修复全部计划任务（管理员） |
| `D:\KaiFa\wb-proxy\25-Auto-Token\checkin-log.jsonl` | 签到 | 结果日志（不入库） |
| `D:\KaiFa\wb-proxy\Mizuki-Lab\codearts-creds-json.py` | Lab | CodeArts 凭据解析（私有，不发布） |
| `D:\KaiFa\wb-proxy\Mizuki-Lab\refresh-autoclaw.cjs` | Lab | AutoClaw token 刷新（私有，不发布） |

这些路径在脚本里是写死的。改根目录时，至少检查：

```powershell
Select-String -Path 'D:\KaiFa\wb-proxy\25-Auto-Token\*.py','D:\KaiFa\wb-proxy\25-Auto-Token\*.ps1','D:\KaiFa\wb-proxy\25-Auto-Token\*.cjs' -Pattern 'D:\\KaiFa\\wb-proxy'
```

## 3. HTTP 契约

25-Auto-Token 只依赖 Router 的一个端点：

```http
GET http://127.0.0.1:8899/health
```

返回结构（节选）：

```json
{
  "ok": true,
  "port": 8899,
  "backends": [
    {
      "id": "workbuddy-cn",
      "enabled": true,
      "status": "healthy",
      "tokenPresent": true,
      "requests": 12,
      "failures": 0,
      "drainedUntil": null,
      "lastError": null
    }
  ],
  "virtualModels": ["auto", "reasoning", "fast"]
}
```

`run-checkin.ps1` 只把它当存活探针：HTTP 200 就认为 router 可用；连不上就用 `D:\nodejs\node.exe` 拉起，等 5 秒，然后继续签到。

### Router 什么时候读新 token

- `tokenSource.type = file` 与 `browserState`：**每个请求重新读文件**。WorkBuddy 刷新后写回 `workbuddy-cn-browser.json`，下一次聊天请求立即生效，不用重启。
- `tokenSource.type = wincred`：Router 内有 5 分钟缓存，轮换后最多等 5 分钟。

## 4. 凭据契约

同一份凭据同时服务两个项目，**不要在 25-Auto-Token 里再复制一份**。

| 签到 tag | 读取的文件 | 关键字段 | 生产者 / 刷新方式 |
| --- | --- | --- | --- |
| `qoder-cn` | `backends\qoder-cn-browser.json`，回退 `backends\qoder-auth.json` 的 `CN.token` | `token` 或 `access` | Qoder 客户端 / 浏览器登录 |
| `qoder-intl` | `backends\qoder-intl-browser.json`，回退 `backends\qoder-auth.json` 的 `INTL.token` | 同上 | 同上 |
| `workbuddy-cn` | `backends\workbuddy-cn-browser.json`，回退 `..\wb-codex-proxy-dist\token.json` | `token` / `refresh` / `uid` / `domain` / `exp` | `scripts\workbuddy-login.py`；到期前 5 分钟自动 refresh 并写回 |
| `trae-cn` | `backends\trae-cn-auth.json` | `device` / `userId` / `token` / `refreshToken` | `refresh-trae-auth.cjs` 到期前 24 小时无界面续期并回写客户端 `storage.json`；`decode-trae-auth.cjs` 只做解码兜底 |
| `codearts` | `backends\codearts-browser.json` 优先，否则 `backends\codearts-adapter.js` → `loadCreds()` | `accessKey` / `secretKey` / `securityToken` / `exp` | `Mizuki-Lab\codearts-creds-json.py`；适配器缓存 60 秒；临时凭据约 2 小时，**只有已登录的桌面会话**能让客户端续期 |
| `autoclaw` | `backends\autoclaw-access.json` | `access` | 过期前 5 分钟调用 `Mizuki-Lab\refresh-autoclaw.cjs` |
| `kimi` / `officeace` / `qwenwork-cn` / `qwenwork-intl` / `trae-global` | — | — | 没有签到接口，记 `n/a` |
| `zcode` | — | — | feed 可用但暂无可领取计划，记 `n/a` |

`backends\*.json` 全部被 `.gitignore` 排除；25-Auto-Token 仓库里没有任何 token。

### WorkBuddy 的刷新细节

- 触发条件：`exp <= now + 300s` 且文件里有 `refresh`。
- 端点：`POST https://copilot.tencent.com/v2/plugin/auth/token/refresh`。
- 成功后写回新的 `token`、`refresh`、`exp`；`refresh` 会轮换。
- **不要同时跑两个签到**：两个进程同时 refresh 可能让其中一个拿到已失效的 refresh token。计划任务已设 `MultipleInstances=IgnoreNew`。

## 5. 启动顺序与幂等

1. Router 可以先起，也可以由 `run-checkin.ps1` 拉起。
2. `auto-checkin.py` 按固定顺序执行：qoder-cn → qoder-intl → workbuddy-cn → trae-cn → codearts → autoclaw → 其余记 `n/a`。
3. 每个后端都是「先查状态、已签就跳过」，所以重复跑不会重复领；失败也只影响当次。
4. `run-checkin.ps1` 用仓库根目录的 `.checkin.lock` 做**跨会话文件锁**：SYSTEM 任务和用户任务同时被触发时只让一个执行（`Local\` 互斥量在 SYSTEM 会话里对用户会话无效，压不住 WorkBuddy 的 refresh 竞争）。锁超过 15 分钟视为僵尸锁自动清除。
5. 当天日锁只认 `transient=0` 的那次完成记录；有 DNS / 连接类失败时不落锁，允许再跑一次。
6. 网络兜底：系统 DNS 连续 20 秒不通时，`checkin-common.ps1` 把活动网卡临时切到 `223.5.5.5` / `119.29.29.29`，结束时（含异常退出的下一次运行）按 `.dns-fallback.json` 还原。切换需要管理员权限，Boot / WakeAndCheckin 任务都是提权主体。
7. 时间预算：`-AutoPowerOff` 档以 `开机时刻 + 10 分钟` 为硬上限，提前 75 秒停止等待并进入关机；DNS 等待不超过 150 秒，每轮签到至少剩 90 秒才开跑，重试间隔在 5-45 秒之间按剩余时间收缩。`run-checkin.ps1` 通过 `CHECKIN_BUDGET_END`（Unix 秒）把截止时间传给 `auto-checkin.py`，后者在剩余不足 60 秒时停止后续后端并记一条 `[budget] pending`，HTTP 超时也会被压进剩余预算。
8. 日志逐行追加到 `checkin-log.jsonl`，字段为 `ts / tag / outcome / detail`。

## 6. 任务链

| 任务 | 触发 | 动作 | 备注 |
| --- | --- | --- | --- |
| `25-Auto-Token-WakeAndCheckin` | 每天 09:55 | `run-checkin.ps1 -AutoPowerOff` | `WakeToRun`，RTC 从关机状态唤醒；签完自动断电 |
| `25-Auto-Token-Checkin-0100` | 每天 01:00 | `run-checkin.ps1` | 25 点档；`StartWhenAvailable=false`，不补跑 |
| `25-Auto-Token-Boot` | 开机 + 2 分钟 | `run-checkin.ps1 -AutoPowerOff` | SYSTEM 主体，未登录也跑；冷启动兜底 |
| `25-Auto-Token-AfterLogon` | 登录 + 6 分钟 | `run-checkin.ps1` | 用户主体；日锁未干净（有 `pending`）时才补签 |
| `25-Auto-Token-PowerOffAfterCheckin` | 10:00 起每 2 分钟（至 10:20） | `power-off-after-checkin.ps1` | SYSTEM；无人登录才断电 |
| `25-Auto-Token-PowerOffWhenIdle` | 10:00 起每 2 分钟（至 10:20） | `power-off-after-checkin.ps1` | 用户主体；本机空密码自动登录，改看键鼠空闲 |

> 这台机器的账号 `1` **没有密码**，每次开机自动登录，`Win32_ComputerSystem.UserName` 永远非空——所以只靠 SYSTEM 的「无人登录」判断，机器永远不会自己关。用户实例补上了这一层：自动登录不产生输入，`GetLastInputInfo` 的空闲分钟数会接近开机时长；这种情况安静满 4 分钟就关，平时仍按 10 分钟空闲，并拒绝处理 09:50 之前就已开机的会话（避免白天正常使用时误关）。

> 断电源的安全检查有四层：**当天签到流程跑完** + **没有签到/补签在跑（文件锁空闲）** + **在电池上** + **没人在用**。`run-checkin.ps1` 正常结束时写 `boot check-in done fail=N transient=M pending=K`；只有 `transient=0` 且 `pending=0` 才算当天的干净运行，日锁才会生效。某个后端 401 不会阻止关机，只有 DNS/连接这类瞬时失败才会触发当场重试（最多 3 轮，但必须塞进开机后 10 分钟的预算里）。

### 为什么关机任务必须是 SYSTEM

旧的 `ShutdownAfterCheckin` 有三重问题，叠在一起就是「签完不关机、第二天不唤醒」：

1. `DisallowStartIfOnBatteries=true`——电池供电时任务根本不启动；
2. 主体是 `InteractiveToken`——没人登录时也不启动；
3. 10:30 才关，而机器满电只能撑 30-50 分钟，经常提前没电。

现在的链条反过来：09:55 唤醒 → SYSTEM 任务跑完约 1 分钟 → 立刻关机。关机后 RTC 闹钟由 Windows 重新挂上，第二天照常响。整个流程以**开机后 10 分钟**为硬上限：DNS 兜底最多等 150 秒，重试必须塞进剩余预算，兜底断电任务 10:00 就开始值守。

> 如果将来 C 盘腾出约 40% 内存的空间，`Invoke-HostPowerOff` 会自动改用休眠（`shutdown /h`），唤醒更快、还能保留登录会话；现在磁盘不够，走关机。

## 7. 验证与排障

### 先看三样

```powershell
# 1) router 活着吗，token 在不在
Invoke-RestMethod http://127.0.0.1:8899/health |
  Select-Object ok, port

(Invoke-RestMethod http://127.0.0.1:8899/health).backends |
  Where-Object enabled |
  Select-Object id, status, tokenPresent, lastError

# 2) 最近签到结果
Get-Content 'D:\KaiFa\wb-proxy\25-Auto-Token\checkin-log.jsonl' -Tail 20

# 3) 包装脚本日志
Get-Content 'D:\KaiFa\wb-proxy\25-Auto-Token\boot-checkin.log' -Tail 30
```

### outcome 怎么读

| outcome | 含义 |
| --- | --- |
| `claimed` | 本次领取成功 |
| `done` | 今天已经签过，幂等跳过 |
| `inactive` | 活动未开启 |
| `refresh` | 正在刷新凭据，后面通常还有一条结果 |
| `pending` | 凭据过期且当前会话续不了；留给登录补签任务，不算失败 |
| `fail` | 失败，`detail` 里有 HTTP 码或原因 |
| `n/a` | 该后端没有签到接口，正常 |
| `check` | 需要人工看 `detail` |

### 常见故障

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| qoder `campaigns HTTP 401` | token 过期 / 浏览器状态失效 | 重新登录 Qoder，确认 `qoder-*-browser.json` 或 `qoder-auth.json` 更新 |
| workbuddy `status HTTP 401` | 登录账号不对或 token 过期 | 跑 `scripts\workbuddy-login.py`，确认 `uid` 是要签到的账号 |
| workbuddy `refresh` 后仍失败 | refresh token 已被轮换 / 失效 | 重新浏览器登录；避免并发签到 |
| `getaddrinfo failed` / `ENOTFOUND` 连续出现 | 开机后路由器 DNS 还没恢复，或 WLAN 正在重连 | 脚本会在 20 秒后切公网 DNS 并自动还原；若公网也不通，查 `netsh wlan show interfaces` 和网关 |
| codearts `creds expired/401` | 客户端没有刷新出新的 AK/SK | 手动启动 CodeArts 客户端，等 20 秒后再跑；脚本自身最多等 60 秒；SYSTEM 档记 `pending` 属正常 |
| autoclaw `FAIL token refresh` | 刷新脚本或客户端登录失效 | 先打开 AutoClaw 客户端确认登录，再跑 `Mizuki-Lab\refresh-autoclaw.cjs` |
| trae `FAIL token expired` | refresh token 也过期（约 6 个月） | 重新扫码登录一次 Trae CN；平时的续期由 `refresh-trae-auth.cjs` 自动完成 |
| `health` 连不上 | router 没起 / node 路径不对 / 端口被占 | 手动 `node router.cjs`；检查 `start-router.ps1` 里的 `D:\nodejs\node.exe` |
| `tokenPresent: false` | 文件路径或字段名不对 | 对照第 4 节检查 JSON 字段 |
| 计划任务没跑 | 任务名/路径改了，或权限不足 | 在任务计划程序里看「上次运行结果」，确认动作指向当前路径 |
| 09:55 没被唤醒 | 唤醒定时器被禁用，或机器是睡眠（S0）而不是关机 | `powercfg /q SCHEME_CURRENT SUB_SLEEP RTCWAKE` 应为 `0x00000001`；确认前一晚是关机而不是合盖 |
| 签完没断电 | 接着电源、有人在用，或 SYSTEM 看到自动登录会话 | 看 `boot-checkin.log` 里的 `power off skipped` / `user active` 原因；两个兜底任务 10:00-10:20 每 2 分钟重试 |
| 开机任务报「用户未登录」 | 主体还是 `InteractiveToken` | 重跑 `apply-schedule-fix.ps1`，Boot 任务主体应为 SYSTEM |

## 8. 变更检查清单

- **改根目录**：更新 `auto-checkin.py` 的 `BD` / `LOG`、`run-checkin.ps1`、`checkin-common.ps1`、`power-off-after-checkin.ps1`、`apply-schedule-fix.ps1`、`checkin-*.cjs`、`decode-trae-auth.cjs`、`refresh-trae-auth.cjs`，再重跑一次 `apply-schedule-fix.ps1` 刷新任务动作。
- **改端口**：`router-config.json` 的 `port`、`run-checkin.ps1` 的 health URL、Codex / Claude 客户端配置。
- **加后端**：`router-config.json` 加 backend 与 virtualModels 候选；`auto-checkin.py` 加签到函数或 `n/a`；同步 README 与本文。
- **换凭据**：file / browserState 下一次请求即生效；wincred 最多等 5 分钟；WorkBuddy 这类客户端可能需要重启。
- **发布前**：`git status --ignored`，确认 `backends/*.json`、`checkin-log.jsonl`、`boot-checkin.log`、任务 XML 都没被跟踪。

## 9. 安全边界

- 凭据只放 `Mizuki-Router\backends\`，两个仓库都不提交。
- 日志包含账号活动与领取记录，不要贴到 issue 或 commit。
- 只用于自己的账号；自动化签到可能触及平台条款，自行确认风险。

## 10. 最小对接检查

1. `Test-Path 'D:\KaiFa\wb-proxy\Mizuki-Router\backends'` 为真。
2. `Invoke-RestMethod http://127.0.0.1:8899/health` 返回 `ok: true`。
3. `python auto-checkin.py` 至少出现一个 `claimed` 或 `done`。
4. `/health` 里对应后端的 `tokenPresent` 为 `true`。
5. 通过 Router 发一条 `fast` 测试消息，确认能出话。

---

*线接好了，剩下的交给 25 点。*
