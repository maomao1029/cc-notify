# cc-notify — Windows 终端版

在终端里用 Claude Code 时，Claude 需要你确认权限，会弹出一个**置顶三按钮对话框**，点一下就行，不用切回终端。Claude 空闲等你输入时也会弹提醒。

不依赖 VS Code、Python、Node——只用 Windows 自带的 PowerShell（WinForms 弹窗），通过 Claude Code 自带的 **hooks** 机制工作，所以 Windows Terminal / PowerShell / cmd / Git Bash 里都生效。

## 安装

**方式一：一键安装器（推荐）**

到 [Releases 页面](https://github.com/maomao1029/cc-notify/releases/latest) 下载 `cc-notify-setup.exe`，双击运行，点「安装 / 重新安装」即可。卸载也同样点「卸载」。

![安装器](img/installer.png)

**方式二：源码安装**

把本 `windows` 文件夹复制到目标电脑任意位置，**双击 `install.cmd`** 即可。

安装脚本会：
1. 把 `hook.ps1` 复制到 `%USERPROFILE%\.cc-notify\`
2. 在 `%USERPROFILE%\.claude\settings.json` 中写入两条 hooks（保留你已有的配置，重复安装不会重复写；首次修改前备份为 `settings.json.cc-notify.bak`）

安装后新开一个 `claude` 会话即生效。

> 前提：Claude Code 版本 ≥ 2.1（支持 `PermissionRequest` hook，本机 2.1.191 验证通过）。

## 什么时候会弹窗？

| 时机 | 弹窗 |
|------|------|
| Claude 要执行命令 / 改文件等，需要你确认权限 | 三按钮：**允许本次** / **始终允许**（有可持久化规则时才显示）/ **拒绝** |
| Claude 完成回复、空闲等待你输入 | 提醒窗，点"知道了"或 20 秒自动关闭 |
| 权限提示落到终端里（比如你关掉了弹窗，或问答类确认） | 提醒窗："请在终端中处理权限确认" |

![弹窗](img/dialog.png)

- 弹窗**置顶**、居中，不会被别的窗口挡住
- **仅鼠标点击有效**：键盘乱按（Enter/空格/Esc）不会误触按钮
- 点"始终允许"会带回 Claude 建议的权限规则，同类操作以后不再询问
- 弹窗 5 分钟不操作会自动关闭，此时不干预，退回终端原生确认流程
- 关闭窗口（X）同样等于不干预

## 测试

- 双击 `test-permission.cmd`：弹出权限确认示例窗，点按钮后会在终端打印 hook 返回值
- 双击 `test-notify.cmd`：弹出空闲提醒示例窗

## 配置（可选）

复制 `cc-notify.json.example` 为 `%USERPROFILE%\.cc-notify.json` 后按需修改：

```json
{
    "dialog_timeout_seconds": 300,
    "notification_timeout_seconds": 20,
    "sound": true,
    "notify_idle": true,
    "notify_permission_fallback": true,
    "ignored_tools": [],
    "debug_log": false
}
```

| 字段 | 说明 |
|------|------|
| `dialog_timeout_seconds` | 权限弹窗自动关闭秒数（默认 300，0 = 不自动关闭；hook 超时上限为 700 秒，设得更大请同步改 `settings.json` 里 `PermissionRequest` 的 `timeout`） |
| `notification_timeout_seconds` | 提醒弹窗自动关闭秒数（0 = 不自动关闭） |
| `sound` | 弹窗时是否播放系统提示音 |
| `notify_idle` | Claude 空闲等待输入时是否弹提醒 |
| `notify_permission_fallback` | 权限提示落到终端时是否弹提醒 |
| `ignored_tools` | 不弹窗的工具名列表（如 `["Read"]`），这些工具保持终端原生确认 |
| `debug_log` | 开启后把每次 hook 调用记录到 `%USERPROFILE%\.cc-notify\hook.log` |

（Linux 版的 `patterns` / `ignore_patterns` / `cooldown_seconds` 字段在 Windows 版中没有作用，留着也不影响。）

## 卸载

双击 `uninstall.cmd`：从 `%USERPROFILE%\.claude\settings.json` 移除 cc-notify 的 hooks，其他配置保持不变。
`%USERPROFILE%\.cc-notify\` 目录和 `~/.cc-notify.json` 配置会保留，可手动删除。

## 工作原理

```
claude (任意终端)
    │  hooks, stdin/stdout 传 JSON
    ▼
hook.ps1（PowerShell + WinForms）
    ├─ PermissionRequest：在终端权限框弹出前拦截
    │    弹三按钮窗 → 输出 decision JSON 代答（allow / allow+规则 / deny）
    │    无输出 → 退回终端原生确认
    └─ Notification：空闲等待输入 / 权限提示落到终端 → 弹提醒窗
```

- 安装写入的 hook 命令采用 exec 形式（`command: powershell.exe` + `args`），不经过 shell，路径再怪也不会被引号坑
- 弹窗互斥（命名 Mutex）：多个请求排队，不会叠窗；权限弹窗开着时不再弹空闲提醒

## 限制

- 只处理**工具权限确认**。若 Claude 以问答形式在终端里提问（如 AskUserQuestion、计划批准），弹窗无法代答，但会收到"请在终端中处理"的提醒
- 弹窗基于 PowerShell 5.1（Windows 10/11 自带），无需安装任何东西；如果你的电脑禁用了 PowerShell，需要先恢复

## 从源码构建安装器 exe

需要 .NET Framework 4（Windows 10/11 自带 `csc.exe`，无需安装 SDK）。在仓库根目录运行：

```cmd
windows\build-exe.cmd
```

产物为 `dist\cc-notify-setup.exe`：单文件自包含，内嵌 `hook.ps1` 和 `install.ps1`。
支持静默命令行模式（方便脚本化）：`cc-notify-setup.exe /install`、`cc-notify-setup.exe /uninstall`。

## 文件说明

| 文件 | 用途 |
|------|------|
| `hook.ps1` | 核心：hook 输入解析 + 弹窗 + 决策输出（`-Simulate` 参数供自动化测试） |
| `install.ps1` | 安装/卸载逻辑（`-Uninstall` 为卸载） |
| `setup/Setup.cs` | 图形化安装器源码（编译为 `cc-notify-setup.exe`） |
| `build-exe.cmd` | 一键构建安装器 |
| `install.cmd` / `uninstall.cmd` | 双击入口（源码安装） |
| `test.ps1` / `test-permission.cmd` / `test-notify.cmd` | 弹窗测试 |
| `cc-notify.json.example` | 配置样例 |
| `img/` | README 截图 |
