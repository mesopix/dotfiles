# git-config-sync

把仓库中维护的 [`config/gitconfig`](config/gitconfig) 同步到当前用户的全局 Git 配置：安装器把文件复制到 `%APPDATA%\git-config-sync\gitconfig`，并在全局配置中追加一条指向它的 `include.path`。

因此，托管配置会覆盖之前定义的同名全局配置，但不影响仓库级配置和命令行 `-c` 配置；你已有的其他全局配置不会被修改或删除。

## 依赖

| 依赖 | 用途 | 安装 |
|---|---|---|
| git | 写入全局配置、校验语法 | [git-scm.com/downloads](https://git-scm.com/downloads) |
| PowerShell 5.1+ | 运行安装器 | Windows 自带 |

安装器是 PowerShell 脚本 [`install.ps1`](install.ps1)，兼容 Windows PowerShell 5.1，只依赖 PowerShell 和 git。

## 安装

### 一键安装（推荐）

下面的命令会从 GitHub 下载安装器到内存并直接执行，不会在当前目录或 `%TEMP%` 留下安装脚本文件。

**安装**：

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync/install.ps1')))
```

**卸载**：

```powershell
& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/mesopix/dotfiles/main/git-config-sync/install.ps1'))) -Uninstall
```

安装器会自动完成：

1. 从 GitHub 下载 `config/gitconfig` 并写入 `%APPDATA%\git-config-sync\gitconfig`。写入前先用 git 校验语法，经临时文件 + 改名原子更新，非法配置不会破坏已安装的版本；
2. 在 `%USERPROFILE%\.gitconfig` 中追加一条 `include.path` 指向托管文件——全部通过 `git config` 完成，不会触碰文件里的其他配置；
3. 依赖检查：git 缺失时给出安装链接。

重复执行安装是安全的：托管配置内容没有变化时不写文件；`include.path` 已存在时不重复添加；重复条目会自动合并为一条。没有任何改动时只输出一行 `Already up to date — nothing to do.`，不会让人误以为失败。

卸载只移除指向托管文件的 `include.path` 条目并删除托管文件，其他全局配置与其他 `include.path` 条目均不受影响。

### 手动安装

1. 把 `config/gitconfig` 复制到 `%APPDATA%\git-config-sync\gitconfig`。
2. 执行（把路径换成上一步的绝对路径）：

```powershell
git config --global --add include.path "C:/Users/yourname/AppData/Roaming/git-config-sync/gitconfig"
```

## 修改配置

编辑 [`config/gitconfig`](config/gitconfig) 后 push 到 GitHub，再重新执行上面的 PowerShell 安装命令即可同步到本机。

> 旧版安装器的托管路径与 `include.path` 写法与现在完全一致，装过的机器直接重跑安装器即可无缝切换，无需先卸载。
