# cc-notify

> 让它帮你干活，你去刷剧、浏览网页、做任何事。

Claude Code 需要确认时，桌面上会弹出一个三按钮对话框，点一下就行，不用切回来。真正的效率提升 —— 不用盯着屏幕等它问你。

![Windows 弹窗](windows/img/dialog.png)

## 平台支持

| 平台 | 支持方式 | 状态 |
|------|----------|------|
| Windows 10/11 | 终端 CLI（Claude Code hooks + 一键安装器） | ✅ 完整支持 |
| Linux (Ubuntu / GNOME) | VS Code 扩展 / 终端 PTY | ✅ 完整支持 |
| macOS | — | ❌ 不支持 |

## Windows 一键安装（推荐）

1. 打开 [Releases 页面](https://github.com/maomao1029/cc-notify/releases/latest) 下载 `cc-notify-setup.exe`
2. 双击运行，点「安装 / 重新安装」
3. 看到“安装完成”后，新开一个终端（Windows Terminal / PowerShell / cmd / Git Bash 都行）运行 `claude` 即生效

要求：Windows 10/11（自带 PowerShell，无需安装 Python/Node）；Claude Code ≥ 2.1。

![安装器](windows/img/installer.png)

安装器做的事情（全部离线、只改当前用户目录，不需要管理员权限）：

- 把 `hook.ps1` 复制到 `%USERPROFILE%\.cc-notify\`
- 在 `%USERPROFILE%\.claude\settings.json` 中写入两条 hooks，**保留你已有的配置**（重复安装不会重复写；首次修改前自动备份为 `settings.json.cc-notify.bak`）

**卸载**：再次运行 `cc-notify-setup.exe`，点「卸载」即可恢复原样（其他配置不受影响）。

不想用 exe？也可以拷贝本仓库后双击 `windows\install.cmd`（或 `powershell -NoProfile -ExecutionPolicy Bypass -File windows\install.ps1`）。
更详细的说明见 [windows/README.md](windows/README.md)。

### 什么时候会弹窗？

| 时机 | 弹窗 |
|------|------|
| Claude 要执行命令 / 改文件等，需要你确认权限 | 三按钮：**允许本次** / **始终允许**（有可持久化规则时才显示）/ **拒绝** |
| Claude 完成回复、空闲等待你输入 | 提醒窗，点「知道了」或 20 秒自动关闭 |
| 权限提示落到终端里（比如你关掉了弹窗，或问答类确认） | 提醒窗：「请在终端中处理权限确认」 |

- 弹窗**置顶**，不会被其他窗口挡住
- 仅响应**鼠标点击**，键盘乱按（Enter / 空格 / Esc）不会误触
- 点「允许本次」后 Claude 直接继续，**连终端都不用切回去**
- 选择「始终允许」后同类操作不再询问
- 弹窗默认 5 分钟不操作自动关闭，关闭 = 不干预，退回终端原生确认流程

### 配置（可选）

新建 `%USERPROFILE%\.cc-notify.json`，例如：

```json
{
    "dialog_timeout_seconds": 300,
    "notification_timeout_seconds": 20,
    "sound": true,
    "notify_idle": true,
    "ignored_tools": []
}
```

完整字段说明见 [windows/README.md](windows/README.md#配置可选)。

## Linux 使用

> Linux 下有两种模式，均依赖 Python 3.8+ 和 PyGObject（Ubuntu 预装）。

### 模式 B：VS Code 扩展模式

在 VS Code 的 Claude Code 插件中自动工作，无需改变任何使用习惯。

**部署一次，永久生效：**

```bash
# 进入扩展目录
cd ~/.vscode/extensions/anthropic.claude-code-*/resources/native-binary/

# 备份原生二进制
mv claude claude-real

# 创建包装器脚本
cat > claude << 'EOF'
#!/bin/bash
DIR="$(cd "$(dirname "$0")" && pwd)"
exec python3 /path/to/cc-notify/wrapper.py "$DIR/claude-real" "$@"
EOF
chmod +x claude
```

重启 VS Code 后即可生效。在聊天面板正常使用 Claude Code，确权时自动弹窗。

### 模式 A：终端 CLI 模式

直接在终端中包装 `claude` 命令：

```bash
cc-notify claude
```

通过 PTY 代理监控终端输出，检测到确认模式时弹出对话框。

### Linux 弹窗说明

```
┌──────────────────────────────────────┐
│  cc-notify                            │
│  ───────────────────────────────────  │
│  Bash - 需要确认权限                   │
│                                       │
│  描述：列出当前目录下的文件             │
│                                       │
│  预览：                                │
│    ls /home/maoheng/项目/              │
│                                       │
│  请选择操作：                           │
│  ───────────────────────────────────  │
│   [允许本次]   [始终允许]   [拒绝]      │
│    蓝色高亮                  红色       │
└──────────────────────────────────────┘
```

![Linux 弹窗截图](vscode-extension/img/image-20260517132514861.png)

- 弹窗**置顶**，不会被其他窗口挡住
- 仅响应**鼠标点击**，键盘乱按不会误触
- 选择「始终允许」后同类操作不再询问

Linux 配置 `~/.cc-notify.json`：

```json
{
    "patterns": [
        "Y/n", "y/N", "yes/no",
        "Confirm", "Proceed", "Allow",
        "确认", "是否继续"
    ],
    "ignore_patterns": [],
    "cooldown_seconds": 10
}
```

## 工作原理

**Windows（hooks 方式）** — 不依赖终端类型，也不解析终端画面，而是直接用 Claude Code 官方的 hooks 协议：

```
claude（任意终端）
    │  hooks，stdin/stdout 传 JSON
    ▼
hook.ps1（PowerShell + WinForms）
    ├─ PermissionRequest：在终端权限框弹出前拦截
    │    弹三按钮窗 → 输出 decision JSON 代答（allow / allow+规则 / deny）
    │    无输出 → 退回终端原生确认
    └─ Notification：空闲等待输入 / 权限提示落到终端 → 弹提醒窗
```

**Linux（VS Code 扩展）** — 包装原生二进制，拦截 VS Code 扩展与 Claude 之间的 JSON 流：

```
VS Code 扩展
    ↓ JSON 流 (stdin/stdout)
┌─ wrapper.py ──────────────────────────────┐
│  解析 JSON 流                              │
│  检测 can_use_tool 确认请求 → 拦截         │
│  弹出 GTK3 三按钮对话框                     │
│  用户点击 → 注入正确 JSON 回复             │
└────────────────────────────────────────────┘
    ↓ JSON 流
claude-real (原生二进制)
```

## 从源码构建 Windows 安装器

需要 .NET Framework 4（Windows 10/11 自带 `csc.exe`，无需安装 SDK）：

```cmd
windows\build-exe.cmd
```

产物在 `dist\cc-notify-setup.exe`，是一个自包含的单文件安装器（内嵌 `hook.ps1` 和 `install.ps1`）。
它也支持静默命令行模式：`cc-notify-setup.exe /install`、`cc-notify-setup.exe /uninstall`。

## 文件说明

| 文件 | 用途 |
|------|------|
| `windows/` | Windows 终端模式（hooks 方式）：`hook.ps1`、`install.ps1`、`setup/Setup.cs`、`build-exe.cmd` 等，见 [windows/README.md](windows/README.md) |
| `wrapper.py` | Linux VS Code 扩展模式，JSON 协议拦截（主力） |
| `cc-notify.py` | Linux 终端 CLI 模式，PTY 代理 + 文本匹配 |
| `probe.py` | 协议探针，用于分析扩展与 Claude 的通信 |
| `vscode-extension/` | VS Code 扩展（自动部署包装器） |
| `cc-notify.json.example` | Linux 配置文件样例 |

## 限制

- 弹窗只处理**工具权限确认**；若 Claude 以问答形式在终端里提问（如 AskUserQuestion、计划批准），弹窗无法代答，但会收到「请在终端中处理」的提醒

## License

MIT
