# pwsh

在 Windows 的 PowerShell 7 控制台里，根据 PSReadLine 的本地命令历史给出行内建议。例如，之前执行过 `git status --short`，再输入 `git st` 时，行尾可能会出现淡色的 `atus --short`。按 → 接受建议后可以继续编辑，按 Enter 才会执行。

## 快捷键

| 按键 | 作用 |
| --- | --- |
| → | 在行尾接受整条建议，在行内向右移动一个字符 |
| Ctrl + → | 在行尾接受建议的下一个词，在行内按词向右移动 |
| ↑ / ↓ | 根据已输入的前缀查找上一条或下一条历史命令，光标移到行尾。空行时按顺序翻阅历史 |
| Ctrl + R | 输入关键词反向搜索历史，再按一次查找更早的匹配项 |
| Tab | 补全命令、参数或路径。有多个候选项时打开菜单，可用方向键选择 |

## 生效范围

- [配置内容](profile.ps1) 在新开的交互式 `pwsh` 控制台中生效。使用随 PowerShell 提供的 PSReadLine，不安装额外模块，也不改变历史文件的位置或保存策略。
- [行内预测](https://learn.microsoft.com/zh-cn/powershell/scripting/learn/shell/using-predictors) 需要支持预测的 PSReadLine 和支持虚拟终端的控制台。预测不可用时仍可用 ↑ / ↓ 和 Ctrl + R 搜索历史。未加载 PSReadLine 或输入输出被重定向时跳过配置。
- 只管理当前用户文档目录下的 `PowerShell\Microsoft.PowerShell_profile.ps1`，不改动 Windows PowerShell 5.1 的启动文件。用 `-NoProfile` 启动时不会加载此配置。

## 更新与还原

首次修改已有启动文件前，安装器会在同目录保存原始备份 `.mesopix-pwsh.profile.bak`。配置放在标有 `mesopix/dotfiles/pwsh` 的注释之间。重复安装只更新这个区块。个人设置请写在区块外，写在后面的快捷键绑定会优先生效。

卸载会移除托管区块和工具创建的备份，保留区块外的改动及命令历史。工具新建的启动文件和目录如果已空，也会一并清理。若区块或备份被改动，安装器会停止，避免误删个人配置。
