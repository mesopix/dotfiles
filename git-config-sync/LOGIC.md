# git-config-sync 安装与卸载逻辑

本文用中文文字伪代码描述 [`install.ps1`](install.ps1) 的安装与卸载逻辑。配套测试脚本为 [`test.ps1`](test.ps1)。

## 参数

- `-Source <路径>`：可选。指定本地 `gitconfig` 作为来源；为空时从 GitHub raw URL 下载。
- `-Uninstall`：执行卸载；默认为安装。
- `-Test`：开启测试模式。未指定 `-TestRoot` 时，自动在系统临时目录创建 `git-config-sync-test-<随机 GUID>` 作为隔离目录，并在脚本结束时清理。
- `-TestRoot <目录>`：开启测试模式，并使用指定目录作为隔离根目录（脚本退出后不删除该目录）。
- `-Help`：打印帮助后正常结束。

## 路径确定、测试模式与 Git 配置作用域

```text
测试模式 = 指定了 -Test 或 -TestRoot 非空

若 测试模式：
    若 -TestRoot 非空：
        TestBase = 绝对路径(-TestRoot)
    否则：
        TestBase = 系统临时目录 / ("git-config-sync-test-" + 随机 GUID)
        记录 AutoTestRoot = TestBase（用于结束时清理）
    MANAGED_DIR = TestBase / "appdata" / "git-config-sync"
    HomeDir = TestBase / "home"
    GlobalConfigPath = HomeDir / ".gitconfig"
否则：
    若 环境变量 APPDATA 为空：
        抛出错误："APPDATA is not set"
    MANAGED_DIR = %APPDATA% / "git-config-sync"

MANAGED = MANAGED_DIR / "gitconfig"
MANAGED_INCLUDE = 把 MANAGED 中的反斜杠全部替换为正斜杠

函数 Git配置命令(附加参数)：
    若 测试模式：
        执行 git config --file GlobalConfigPath + 附加参数
    否则：
        执行 git config --global + 附加参数

测试模式下在首次执行 Git 配置操作前创建 HomeDir；
所有 Git 配置读写只针对隔离的 GlobalConfigPath，不访问真实全局 Git 配置。
```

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

    // 1. 前置检查
    若 找不到 git 命令：
        抛出错误：需要 git 同步配置和校验语法
    若 测试模式：
        强制创建目录 HomeDir

    // 2. 获取 gitconfig 字节内容
    若 SourcePath 非空：
        若 SourcePath 不存在 或 不是文件：
            抛出 file not found 错误
        SourceBytes = 读取 SourcePath 的全部字节
        记录通知 "using local source: <绝对路径>"
    否则：
        下载 URL："https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync/gitconfig"
        使用 WebClient 下载字节到 SourceBytes
        若下载失败：
            抛出 download failed 错误并附带 -Source 提示
        记录通知 "fetched gitconfig from GitHub"

    // 3. 安装或更新托管文件（校验通过后才原子替换）
    FileChanged = 安装托管文件(SourceBytes)

    // 4. 确保全局 include.path 指向托管文件
    IncludeChanged = 确保 include.path()

    // 5. 汇总输出
    若 FileChanged 为假 且 IncludeChanged 为假：
        打印 "Already up to date — nothing to do."
    否则：
        输出期间记录的全部通知
        打印 "Sync complete. Managed config overrides same-name global settings and takes effect immediately."


函数 安装托管文件(SourceBytes)：

    若 MANAGED 已存在：
        ExistingBytes = 读取 MANAGED 全部字节
        若 字节逐一比较(ExistingBytes, SourceBytes) 完全相同：
            记录通知 "managed config is already up to date: MANAGED"
            返回 false
        否则：
            记录警告：已有托管配置与来源不同，将被覆盖，本地修改会丢失

    强制创建目录 MANAGED_DIR
    Temp = MANAGED_DIR / (".gitconfig-" + 当前进程 ID + ".tmp")
    尝试：
        把 SourceBytes 写入 Temp
    若写入失败：
        删除 Temp（忽略删除错误）
        抛出 unable to write 错误

    // 在替换前先用 git 校验临时文件语法
    Result = 执行 git config --file Temp --list
    若 Result 状态码 != 0：
        删除 Temp（忽略删除错误）
        抛出 invalid gitconfig source 错误（原 MANAGED 保持不变）

    尝试：
        用 Temp 强制改名覆盖 MANAGED
    若失败：
        删除 Temp（忽略删除错误）
        抛出 unable to move 错误

    记录通知 "installed managed config: MANAGED"
    返回 true


函数 确保 include.path()：

    // 读取当前全局配置中的所有 include.path
    AllPaths = 执行 Git配置命令(--get-all include.path) 的输出按行拆分
               （命令返回非 0 或无输出时视为空列表）
    Found = 筛选 AllPaths 中与 MANAGED_INCLUDE 路径等价的条目
            （斜杠统一为正斜杠后忽略大小写比较）

    若 Found 数量 == 1 且 Found[0] 与 MANAGED_INCLUDE 逐字符完全相同：
        记录通知 "global include.path already set: MANAGED_INCLUDE"
        返回 false

    若 Found 数量 > 1：
        记录警告：发现重复 include.path，将合并为一条

    若 Found 数量 > 0：
        对 Found 去重后的每个原始拼写 Stored：
            Pattern = "^" + 正则转义(Stored) + "$"
            执行 Git配置命令(--unset-all include.path Pattern)
            若命令状态码 != 0 且 != 5：
                抛出 unable to update global include.path 错误

    执行 Git配置命令(--add include.path MANAGED_INCLUDE)
    若命令状态码 != 0：
        抛出 unable to write global include.path 错误
    记录通知 "added include.path to global config: MANAGED_INCLUDE"
    返回 true
```

安装幂等性要点：托管文件字节一致时不重写；全局 `include.path` 已恰好存在一条完全匹配的条目时不重写；重复或不同拼写的旧条目会被合并成一条标准条目；其他工具的 `include.path` 始终保留。

## 卸载逻辑

```text
函数 卸载()：

    // 1. 前置检查
    若 找不到 git 命令：
        抛出错误：需要 git 同步配置和校验语法
    若 测试模式：
        强制创建目录 HomeDir

    Changed = false

    // 2. 移除指向托管文件的 include.path 条目
    AllPaths = 读取所有 include.path（测试模式读取隔离配置文件）
    Found = 筛选 AllPaths 中与 MANAGED_INCLUDE 路径等价的条目
            （斜杠统一为正斜杠后忽略大小写比较）

    若 Found 数量 > 0：
        对 Found 去重后的每个原始拼写 Stored：
            Pattern = "^" + 正则转义(Stored) + "$"
            执行 Git配置命令(--unset-all include.path Pattern)
            若命令状态码 != 0 且 != 5：
                抛出 unable to update global include.path 错误
            只删除匹配该原始拼写的条目，其他 include.path 保留
        打印 "removed include.path entry pointing to the managed file: MANAGED_INCLUDE"
        Changed = true

    // 3. 删除托管文件
    若 MANAGED 存在：
        强制删除 MANAGED
        尝试强制删除 MANAGED_DIR（目录非空而失败时忽略）
        打印 "deleted MANAGED"
        Changed = true

    // 4. 汇总输出
    若 Changed 为真：
        打印 "Uninstall complete. Other global config and include.path entries were not touched."
    否则：
        打印 "Nothing to uninstall."
```

卸载幂等性要点：重复卸载时，已不存在匹配的 `include.path` 条目则跳过配置修改；托管文件已不存在则跳过删除；没有任何可删除内容时只输出 `Nothing to uninstall.` 且不改动任何文件。
