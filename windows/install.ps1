<#
cc-notify (Windows 终端版) 安装脚本

把 hook.ps1 复制到 ~/.cc-notify/，并在 ~/.claude/settings.json 中写入：
  - PermissionRequest hook : 权限确认 → 弹窗代答（允许本次 / 始终允许 / 拒绝）
  - Notification hook      : Claude 空闲等待输入 / 权限提示落到终端时弹提醒

用法:
  powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File install.ps1 -Uninstall
（也可以直接双击 install.cmd / uninstall.cmd）
#>

param([switch]$Uninstall)

$ErrorActionPreference = "Stop"

$homeDir = $env:USERPROFILE
$ccDir = Join-Path $homeDir ".cc-notify"
$hookSrc = Join-Path $PSScriptRoot "hook.ps1"
$hookDst = Join-Path $ccDir "hook.ps1"
$claudeDir = Join-Path $homeDir ".claude"
$settingsPath = Join-Path $claudeDir "settings.json"
$backupPath = Join-Path $claudeDir "settings.json.cc-notify.bak"

$EventNames = @("PermissionRequest", "Notification")

# ── settings.json 辅助函数 ─────────────────────────────────────────

function Read-Settings {
    if (Test-Path -LiteralPath $settingsPath) {
        $raw = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8
        if (-not [string]::IsNullOrWhiteSpace($raw)) {
            $obj = $raw | ConvertFrom-Json
            if ($null -ne $obj) { return $obj }
        }
    }
    return (New-Object psobject)
}

function Write-Settings($settings) {
    if (-not (Test-Path -LiteralPath $claudeDir)) {
        New-Item -ItemType Directory -Path $claudeDir -Force | Out-Null
    }
    $json = $settings | ConvertTo-Json -Depth 100
    [System.IO.File]::WriteAllText($settingsPath, $json, [System.Text.UTF8Encoding]::new($false))
}

function Get-Prop($obj, [string]$name) {
    $p = $obj.PSObject.Properties[$name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

function Set-Prop($obj, [string]$name, $value) {
    $p = $obj.PSObject.Properties[$name]
    if ($null -eq $p) {
        $obj | Add-Member -NotePropertyName $name -NotePropertyValue $value
    } else {
        $p.Value = $value
    }
}

function Remove-Prop($obj, [string]$name) {
    try { $obj.PSObject.Properties.Remove($name) } catch { }
}

# 该 hook 条目是否由 cc-notify 写入（命令行/参数里含 cc-notify）
function Test-OurHook($hookItem) {
    if ($null -eq $hookItem) { return $false }
    $parts = @()
    if ($hookItem.command) { $parts += [string]$hookItem.command }
    if ($hookItem.args) { $parts += @($hookItem.args | ForEach-Object { [string]$_ }) }
    return (($parts -join " ") -like "*cc-notify*")
}

# 取出某个事件已有的条目（过滤掉 cc-notify 自己的条目后返回其余条目）
function Get-OtherEntries($settings, [string]$eventName) {
    $hooks = Get-Prop $settings "hooks"
    if ($null -eq $hooks) { return }
    $entries = Get-Prop $hooks $eventName
    if ($null -eq $entries) { return }
    foreach ($entry in @($entries)) {
        if ($null -eq $entry) { continue }
        $items = @()
        $entryHooks = Get-Prop $entry "hooks"
        if ($null -ne $entryHooks) {
            $items = @($entryHooks | Where-Object { $null -ne $_ -and -not (Test-OurHook $_) })
        }
        if ($items.Count -gt 0) {
            Set-Prop $entry "hooks" $items
            $entry
        }
    }
}

# ── 卸载 ────────────────────────────────────────────────────────────

if ($Uninstall) {
    if (-not (Test-Path -LiteralPath $settingsPath)) {
        Write-Host "未找到 $settingsPath，无需卸载。"
        return
    }
    $settings = Read-Settings
    $hooks = Get-Prop $settings "hooks"
    if ($null -ne $hooks) {
        foreach ($eventName in $EventNames) {
            $kept = @(Get-OtherEntries $settings $eventName)
            if ($kept.Count -gt 0) { Set-Prop $hooks $eventName $kept }
            else { Remove-Prop $hooks $eventName }
        }
        if (@($hooks.PSObject.Properties).Count -eq 0) { Remove-Prop $settings "hooks" }
        Write-Settings $settings
    }
    Write-Host "已卸载 cc-notify hooks，Claude Code 恢复终端原生确认流程。"
    Write-Host "（~/.cc-notify 目录和 ~/.cc-notify.json 配置保留，可手动删除）"
    return
}

# ── 安装 ────────────────────────────────────────────────────────────

if (-not (Test-Path -LiteralPath $hookSrc)) {
    throw "找不到 hook.ps1: $hookSrc"
}

# 1. 复制 hook.ps1 到 ~/.cc-notify/
if (-not (Test-Path -LiteralPath $ccDir)) {
    New-Item -ItemType Directory -Path $ccDir -Force | Out-Null
}
Copy-Item -LiteralPath $hookSrc -Destination $hookDst -Force

# 2. 备份 settings.json（保留最初状态，只备份一次）
if ((Test-Path -LiteralPath $settingsPath) -and -not (Test-Path -LiteralPath $backupPath)) {
    Copy-Item -LiteralPath $settingsPath -Destination $backupPath
}

# 3. 合并 hooks 到 ~/.claude/settings.json
$settings = Read-Settings
$hooks = Get-Prop $settings "hooks"
if ($null -eq $hooks) {
    $hooks = New-Object psobject
    Set-Prop $settings "hooks" $hooks
}

$psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
if (-not (Test-Path -LiteralPath $psExe)) { $psExe = "powershell.exe" }
$hookArgs = @("-NoProfile", "-NonInteractive", "-STA", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", $hookDst)

$permEntry = New-Object psobject
Set-Prop $permEntry "hooks" @(
    [pscustomobject]@{
        type    = "command"
        command = $psExe
        args    = $hookArgs
        timeout = 700
    }
)

$notifyEntry = New-Object psobject
Set-Prop $notifyEntry "matcher" "idle_prompt|permission_prompt"
Set-Prop $notifyEntry "hooks" @(
    [pscustomobject]@{
        type    = "command"
        command = $psExe
        args    = $hookArgs
        timeout = 30
    }
)

$kept = @(Get-OtherEntries $settings "PermissionRequest")
Set-Prop $hooks "PermissionRequest" (@($kept) + @($permEntry))

$kept = @(Get-OtherEntries $settings "Notification")
Set-Prop $hooks "Notification" (@($kept) + @($notifyEntry))

Write-Settings $settings

# 4. 输出结果
Write-Host ""
Write-Host "cc-notify (Windows 终端版) 安装完成"
Write-Host "  hook 脚本 : $hookDst"
Write-Host "  hooks 配置: $settingsPath  (PermissionRequest + Notification)"
Write-Host "  settings 备份: $backupPath"
Write-Host ""
Write-Host "现在在任意终端（Windows Terminal / PowerShell / cmd / Git Bash）新开一个 claude 会话即可生效。"
Write-Host "  - Claude 请求工具权限时 → 置顶弹窗，点一下即可，不用切回终端"
Write-Host "  - Claude 空闲等待输入 / 权限提示落到终端时 → 弹提醒"
Write-Host ""
Write-Host "测试弹窗: 双击 windows\test-permission.cmd"
Write-Host "卸载    : 双击 windows\uninstall.cmd"
