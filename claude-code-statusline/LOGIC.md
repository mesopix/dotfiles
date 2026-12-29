# claude-code-statusline 安装与卸载逻辑

本文用中文文字伪代码描述 [`install.ps1`](install.ps1) 的安装与卸载逻辑。配套测试脚本为 [`test.ps1`](test.ps1)。

## 参数

- `-Source <路径>`：可选。指定本地 `statusline.sh` 作为来源；为空时从 GitHub raw URL 下载。
- `-Uninstall`：执行卸载；默认为安装。
- `-Test`：开启测试模式。未指定 `-TestRoot` 时，自动在系统临时目录创建 `claude-code-statusline-test-<随机 GUID>` 作为隔离目录，并在脚本结束时清理。
- `-TestRoot <目录>`：开启测试模式，并使用指定目录作为隔离目录（脚本退出后不删除该目录）。
- `-Help`：打印帮助后正常结束。

## 路径确定与测试模式

```text
测试模式 = 指定了 -Test 或 -TestRoot 非空

若 测试模式：
    若 -TestRoot 非空：
        ClaudeDir = 绝对路径(-TestRoot)
    否则：
        ClaudeDir = 系统临时目录 / ("claude-code-statusline-test-" + 随机 GUID)
        记录 AutoTestRoot = ClaudeDir（用于结束时清理）
否则若 环境变量 CLAUDE_CONFIG_DIR 非空：
    ClaudeDir = 绝对路径(CLAUDE_CONFIG_DIR)
否则：
    ClaudeDir = $HOME / ".claude"

Target = ClaudeDir / "statusline.sh"
SettingsPath = ClaudeDir / "settings.json"
```

测试模式下不读取真实的 `CLAUDE_CONFIG_DIR`、`HOME` 或其他用户配置目录，所有读写都发生在隔离的 `ClaudeDir` 中。

## 主流程

```text
尝试：
    若 -Help：
        打印用法和参数说明
        返回
    若 -Uninstall：
        执行卸载逻辑
        返回
    执行安装逻辑(-Source)
最终：
    若 AutoTestRoot 非空：
        递归强制删除 AutoTestRoot（忽略删除错误）
```

## 安装逻辑

```text
函数 安装(SourcePath)：

    // 1. 先校验 settings.json，确保配置损坏时零副作用
    若 SettingsPath 不存在 或 不是文件：
        settings = 空对象
    否则：
        raw = 读取 SettingsPath 全部文本
        若 raw 为空或全空白：
            settings = 空对象
        否则：
            尝试把 raw 解析为 JSON
            若解析失败 或 顶层不是对象：
                抛出错误并终止安装（原文件保持不变）

    // 2. 获取 statusline.sh 字节内容
    若 SourcePath 非空：
        若 SourcePath 不存在 或 不是文件：
            抛出 file not found 错误
        StatuslineBytes = 读取 SourcePath 的全部字节
        打印 "using local source: <绝对路径>"
    否则：
        下载 URL："https://raw.githubusercontent.com/mesopix/dotfiles/main/claude-code-statusline/statusline.sh"
        使用 WebClient 下载字节到 StatuslineBytes
        若下载失败：
            抛出 download failed 错误并附带 -Source 提示
        打印 "fetched statusline.sh from GitHub"

    // 3. 探测 Git Bash
    按顺序检查：
        C:\Program Files\Git\bin\bash.exe
        C:\Program Files (x86)\Git\bin\bash.exe
        %LOCALAPPDATA%\Programs\Git\bin\bash.exe
    若都不存在：
        从 PATH 查找所有 bash.exe，跳过路径包含 \system32\ 的项
    得到 BashPath（找不到则为空）

    // 4. 确保目标目录存在
    若 ClaudeDir 不存在：
        强制创建目录 ClaudeDir

    // 5. 安装或保留 statusline.sh
    SameScript = false
    若 Target 已存在：
        InstalledBytes = 读取 Target 全部字节
        SameScript = 字节逐一比较(InstalledBytes, StatuslineBytes)
        若不相同：
            打印警告：已有 statusline.sh 与安装源不同，将被覆盖，本地修改会丢失

    Changed = false
    若 SameScript：
        若 BashPath 存在：
            用 "bash -n Target" 检查语法；失败则抛错终止
        否则：
            打印警告：未检测到 bash，statusline 需要 Git Bash
        打印 "script already up to date: Target"
    否则：
        TempScript = ClaudeDir / (".statusline.sh-" + 当前进程 ID + ".tmp")
        尝试：
            把 StatuslineBytes 写入 TempScript
            若 BashPath 存在：
                用 "bash -n TempScript" 检查语法
                若语法错误：
                    抛出错误（现有 Target 保持不变）
            用 TempScript 强制改名覆盖 Target
            打印 "installed script: Target"
            Changed = true
        若发生任何异常：
            删除 TempScript（忽略删除错误）
            重新抛出异常

    // 6. 检查 jq（仅警告，不中断安装）
    若 BashPath 存在：
        执行 "bash -c 'command -v jq'"
        若未找到 jq：
            打印警告并提示 "winget install jqlang.jq"

    // 7. 构造 statusLine 命令
    若 BashPath 存在：
        Command = '"' + BashPath(反斜杠转正斜杠) + '" "' + Target(反斜杠转正斜杠) + '"'
    否则：
        打印警告：未找到 Git Bash，写入裸 bash 命令
        Command = 'bash "' + Target(反斜杠转正斜杠) + '"'

    // 8. 合并 settings.json（保留其他所有字段）
    若 settings 已有 statusLine 属性：
        ExistingCommand = settings.statusLine.command
        若 ExistingCommand 非空 且 不等于 Command：
            打印警告：已有 statusLine 配置将被覆盖，原设置会备份到 settings.json.bak
    设置 settings.statusLine = { type: "command", command: Command }

    // 9. 仅当内容变化时原子写入 settings.json
    NextText = 序列化 settings 为 JSON（深度 100，换行统一为 LF，末尾加换行；空对象内容为 "{}"，末尾同样加换行）
    CurrentText = 若 SettingsPath 存在则读取全部文本，否则为空
    若 CurrentText 非空 且 与 NextText 逐字符完全相同：
        打印 "settings already up to date, unchanged: SettingsPath"
        ConfigChanged = false
    否则：
        若 SettingsPath 已存在：
            强制复制 SettingsPath 到 SettingsPath + ".bak"
        TempSettings = ClaudeDir / (".settings.json-" + 当前进程 ID + ".tmp")
        尝试：
            以 UTF-8 无 BOM 把 NextText 写入 TempSettings
            用 TempSettings 强制改名覆盖 SettingsPath
        若异常：
            删除 TempSettings（忽略删除错误）
            抛出 unable to write settings 错误
        打印 "wrote settings: SettingsPath"
        ConfigChanged = true

    // 10. 汇总输出
    若 ConfigChanged 为真：
        打印 "  statusLine command: <Command>"
    Changed = Changed 或 ConfigChanged
    打印空行
    若 Changed：
        打印 "Install complete. Restart Claude Code (or run /statusline) to apply."
    否则：
        打印 "Already up to date, nothing changed."
```

安装幂等性要点：重复安装时，`statusline.sh` 字节一致则不重写；`settings.json` 序列化文本一致则不重写且不刷新 `.bak`；仅当脚本或配置发生变化时才写文件。

## 卸载逻辑

```text
函数 卸载()：

    // 1. 从 settings.json 移除 statusLine
    若 SettingsPath 不存在 或 不是文件：
        打印 "No SettingsPath found, skipped."
    否则：
        读取并校验 SettingsPath 为 JSON 对象
        若解析失败 或 顶层不是对象：
            抛出错误并终止卸载（原文件保持不变）
        若 settings 存在 statusLine 属性：
            强制复制 SettingsPath 到 SettingsPath + ".bak"
            删除 settings.statusLine 属性
            把剩余对象序列化为 JSON 文本（同样 LF、末尾换行、UTF-8 无 BOM）
            先写入 ClaudeDir 下的临时文件 ".settings.json-<进程 ID>.tmp"
            再强制改名覆盖 SettingsPath
            若写入或改名失败：
                删除临时文件并抛出错误
            打印 "removed statusLine from SettingsPath"
        否则：
            打印 "No statusLine entry in settings.json, skipped."

    // 2. 删除 statusline.sh
    若 Target 存在 且 是文件：
        强制删除 Target
        打印 "deleted Target"
    否则：
        打印 "No Target found, skipped."

    // 3. 完成
    打印 "Uninstall complete. Restart Claude Code to restore the default statusline."
```

卸载幂等性要点：重复卸载时，`settings.json` 中已没有 `statusLine` 则跳过且不改写；`statusline.sh` 已不存在则跳过；只有第一次实际移除或删除时才修改文件。
