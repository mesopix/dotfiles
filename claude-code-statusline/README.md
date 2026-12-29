# Claude Code Statusline

一个单文件 bash 脚本（在 Windows 上通过 Git Bash 运行），为 Claude Code 渲染信息丰富的状态栏：模型、上下文占用、目录与 git 分支、会话时长、effort 等级、thinking 状态，以及 5 小时 / 7 天用量进度条。

## 效果

```
Opus 5 │ ✍️ 23% 200k │ ⏱ 12m │ xhigh │ 🧠 Thinking
📁 ~/repos/dotfiles/claude-code-statusline
🌿 master*
current ●●●○○○○○○○  27% ⟳ 3:47pm
weekly  ●○○○○○○○○○  11% ⟳ aug 25, 9:00am
```

- 上下文 / 用量百分比按占用高低变色（绿 → 橙 → 红）
- `*` 表示工作区有未提交改动；`⚡` 前缀表示以 `--dangerously-skip-permissions` 运行
- 限额进度条来自 Claude Code 通过 stdin 传入的 `rate_limits`（官方订阅可用；第三方网关通常不提供，此时自动隐藏该行）

## 依赖

| 依赖 | 用途 | 获取方式 |
|---|---|---|
| bash | 运行脚本 | 安装 [Git for Windows](https://git-scm.com/download/win) 即自带 Git Bash |
| jq | 解析 stdin JSON | `winget install jqlang.jq` |
| git | 显示分支与脏标记（可选） | — |

## 可选项

- **API 兜底**：当 stdin 不含 `rate_limits` 时，可把脚本顶部 `API_FALLBACK_ENABLED` 改为 `true`，脚本会调用 Anthropic 官方 usage API 补全限额显示。凭证从环境变量 `CLAUDE_CODE_OAUTH_TOKEN` 或 `~/.claude/.credentials.json` 运行时读取，脚本内不含任何硬编码密钥。结果缓存于 `/tmp/claude/statusline-usage-cache.json`（60 秒）。
- **渠道标签**：设置环境变量 `CC_CHANNEL`（如 `CC_CHANNEL=pro`），模型名后会追加 `(pro)` 标识，用于区分多个账号 / 网关。

## 说明

- 脚本只读取 Claude Code 每次刷新时通过 stdin 传入的会话 JSON 与本地 transcript 文件，不产生遥测。
- 贡献 / 反馈欢迎提 issue。
