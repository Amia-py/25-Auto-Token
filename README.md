# 25-Auto-Token

> **25 点，Nightcord 见。**

25 点不在时钟上。它是凌晨一点，是家长终于睡下、房门关上之后，才属于你的那一小段时间。

## 为什么叫 25 点

「25 点，Nightcord 见。」来自《世界计划 多彩舞台！feat. 初音未来》——四个在深夜语音工具 Nightcord 上写歌的人。

其中，**朝比奈真冬**是所有人眼里的优等生：成绩好、脾气好、从不让人担心。但母亲一直要求她做个「好孩子」，替她安排好一切，也一点点拿走了她自己想要的东西。她不敢说不，甚至慢慢不知道自己想要什么。Nightcord 是她好不容易找到的容身之处。

（[25 点，Nightcord 见。官方角色页](https://pjsekai.sega.jp/character/unite05/index.html) / [朝比奈真冬](https://pjsekai.sega.jp/character/unite05/mafuyu/index.html)）

这个项目就是给这样的同学准备的。

家长管得严，电脑不是每天都能碰；但后端的签到、额度、连续天数不会等你。于是把这件事交给凌晨的脚本：**你不在的时候，它替你去 25 点报到。** 等你终于能坐到电脑前，积分已经安静地躺在那里了。

> 不是鼓励熬夜。是希望有一天，你不需要再靠 25 点才能做自己。

## 这是什么

全后端每日自动签到脚本。跑一次，遍历所有已接入后端，能签的签、已签的跳过（**幂等**），结果落盘留痕。

## 签到时间

| 计划任务 | 时间 | 说明 |
| --- | --- | --- |
| `25-Auto-Token-Checkin-0100` | **01:00（25 点档）** | 凌晨额外一次 |
| `25-Auto-Token-WakeAndCheckin` | 09:55 | 保留的早晨档（BIOS 唤醒后） |
| `25-Auto-Token-Boot` | 开机时 | 未登录也跑（SYSTEM） |
| `25-Auto-Token-ShutdownAfterCheckin` | 10:30 | 签到完成后关机（安全检查：当天没签成功则不关） |

> `01:00` 就是 25 点。这个档位专门留给白天碰不到电脑的人。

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

*25 点见。就算你不在，签到也会替你到场。*

> 非官方同人项目，与 SEGA / Colorful Palette 无关。「25 点，Nightcord 见。」及相关角色归其各自权利人所有。
