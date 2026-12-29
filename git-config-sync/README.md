# git-config-sync

把仓库中维护的 [`gitconfig`](gitconfig) 同步到当前用户的全局 Git 配置：托管文件位于 `%APPDATA%\git-config-sync\gitconfig`，并通过全局配置中的一条 `include.path` 引入。

因此，托管配置会覆盖之前定义的同名全局配置，但不影响仓库级配置和命令行 `-c` 配置；你已有的其他全局配置不会被修改或删除。

## 功能

- 同步仓库中的 `gitconfig` 到 `%APPDATA%\git-config-sync\gitconfig`，写入前先用 git 校验语法，经临时文件 + 改名原子更新，非法配置不会破坏已安装的版本。
- 在全局配置（`%USERPROFILE%\.gitconfig`）中维护一条指向托管文件的 `include.path`，不会触碰文件里的其他配置。
- 重复同步保持幂等：托管配置内容没有变化时不重写文件；`include.path` 已存在时不重复添加；重复条目会自动合并为一条。
- 移除时只删除指向托管文件的 `include.path` 条目和托管文件本身，其他全局配置与其他 `include.path` 条目均保留。

## 依赖

| 依赖 | 用途 | 获取方式 |
|---|---|---|
| git | 写入全局配置、校验语法 | [git-scm.com/downloads](https://git-scm.com/downloads) |

## 修改配置

编辑 [`gitconfig`](gitconfig) 后 push 到 GitHub，再重新同步即可更新本机配置。
