# 对接说明：25-Auto-Token × Mizuki-Router

> README 讲各自是什么；这份文档讲两者之间的线怎么接、断了怎么查。

## 0. 一句话

25-Auto-Token 不保存凭据，也不实现反代。它每天读取 `Mizuki-Router\backends\` 里的凭据，直接调用各后端签到接口；Mizuki-Router 用同一批凭据为 Codex / Claude Code 出话。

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
| `D:\KaiFa\wb-proxy\25-Auto-Token\run-checkin.ps1` | 签到 | 包装：确保 router 在线 → 跑签到 → 记日志 |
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
| `trae-cn` | `backends\trae-cn-auth.json` | `device` / `userId` / `token` / `refreshToken` | `decode-trae-auth.cjs` 从 Trae 客户端存储解码 |
| `codearts` | `backends\codearts-browser.json` 优先，否则 `backends\codearts-adapter.js` → `loadCreds()` | `accessKey` / `secretKey` / `securityToken` / `exp` | `Mizuki-Lab\codearts-creds-json.py`；适配器缓存 60 秒；过期时拉起 CodeArts 客户端等 20 秒 |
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
4. 日志逐行追加到 `checkin-log.jsonl`，字段为 `ts / tag / outcome / detail`。

## 6. 任务链

| 任务 | 触发 | 动作 | 备注 |
| --- | --- | --- | --- |
| `25-Auto-Token-Checkin-0100` | 每天 01:00 | `run-checkin.ps1` | 25 点档；`StartWhenAvailable` 会在错过时补跑 |
| `25-Auto-Token-WakeAndCheckin` | 每天 09:55 | `run-checkin.ps1` | `WakeToRun`，BIOS 唤醒后跑 |
| `25-Auto-Token-Boot` | 开机 + 2 分钟 | `boot-checkin.vbs` → `run-checkin.ps1` | SYSTEM，未登录也跑 |
| `25-Auto-Token-ShutdownAfterCheckin` | 每天 10:30 | `shutdown-after-checkin.ps1` | 只检查当天有没有 `boot check-in done` 标记 |

> 关机的安全检查是「**当天签到流程有没有跑完**」，不是「每个后端都领取成功」。`run-checkin.ps1` 在脚本正常结束时就会写 `boot check-in done`；某个后端失败不会阻止关机。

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
| `fail` | 失败，`detail` 里有 HTTP 码或原因 |
| `n/a` | 该后端没有签到接口，正常 |
| `check` | 需要人工看 `detail` |

### 常见故障

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| qoder `campaigns HTTP 401` | token 过期 / 浏览器状态失效 | 重新登录 Qoder，确认 `qoder-*-browser.json` 或 `qoder-auth.json` 更新 |
| workbuddy `status HTTP 401` | 登录账号不对或 token 过期 | 跑 `scripts\workbuddy-login.py`，确认 `uid` 是要签到的账号 |
| workbuddy `refresh` 后仍失败 | refresh token 已被轮换 / 失效 | 重新浏览器登录；避免并发签到 |
| codearts `creds expired/401` | 客户端没有刷新出新的 AK/SK | 手动启动 CodeArts 客户端，等 20 秒后再跑 |
| autoclaw `FAIL token refresh` | 刷新脚本或客户端登录失效 | 先打开 AutoClaw 客户端确认登录，再跑 `Mizuki-Lab\refresh-autoclaw.cjs` |
| trae `FAIL token expired` | Trae 客户端存储里的 token 过期 | 打开 Trae CN 让它刷新，再跑 `decode-trae-auth.cjs` |
| `health` 连不上 | router 没起 / node 路径不对 / 端口被占 | 手动 `node router.cjs`；检查 `start-router.ps1` 里的 `D:\nodejs\node.exe` |
| `tokenPresent: false` | 文件路径或字段名不对 | 对照第 4 节检查 JSON 字段 |
| 计划任务没跑 | 任务名/路径改了，或权限不足 | 在任务计划程序里看「上次运行结果」，确认动作指向当前路径 |

## 8. 变更检查清单

- **改根目录**：更新 `auto-checkin.py` 的 `BD` / `LOG`、`run-checkin.ps1`、`checkin-*.cjs`、`decode-trae-auth.cjs`、`shutdown-after-checkin.ps1`、计划任务动作。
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
