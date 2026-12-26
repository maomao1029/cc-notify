<#
cc-notify (Windows 终端版) - Claude Code hook 弹窗确认

由 Claude Code hooks 调用（见 install.ps1 写入的 ~/.claude/settings.json）：
  - PermissionRequest : 终端弹出权限确认框之前拦截，弹置顶对话框代为回答
  - Notification      : Claude 空闲等待输入 / 权限提示落到终端时弹提醒

输入: hook JSON (stdin)
输出: hookSpecificOutput JSON (stdout)；无输出表示不干预，退回终端原生流程

手动测试:
  powershell -NoProfile -ExecutionPolicy Bypass -File hook.ps1 -Simulate allow_once < request.json
  -Simulate allow_once|always|deny 会跳过弹窗直接输出对应决策，供自动化测试使用
#>

param(
    [string]$Simulate = ""
)

$ErrorActionPreference = "Stop"

$script:Config = $null
$script:Mutex = $null
$script:CCForm = $null
$script:CCTimer = $null
$script:CCChoice = $null

# ── 配置 ────────────────────────────────────────────────────────────

function Get-Config {
    $cfg = @{
        dialog_timeout_seconds       = 300   # 权限弹窗自动关闭秒数（关闭=不干预，退回终端确认）
        notification_timeout_seconds = 20    # 提醒弹窗自动关闭秒数
        sound                        = $true # 弹窗时播放系统提示音
        notify_idle                  = $true # Claude 空闲等待输入时弹提醒
        notify_permission_fallback   = $true # 权限提示落到终端时弹提醒
        ignored_tools                = @()   # 这些工具的权限请求不弹窗（保持终端原生流程）
        debug_log                    = $false
    }
    $path = Join-Path $env:USERPROFILE ".cc-notify.json"
    if (Test-Path -LiteralPath $path) {
        try {
            $user = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $user.PSObject.Properties) {
                if ($cfg.ContainsKey($p.Name)) { $cfg[$p.Name] = $p.Value }
            }
        } catch { }
    }
    return $cfg
}

function Write-DebugLog([string]$msg) {
    if (-not $script:Config.debug_log) { return }
    try {
        $dir = Join-Path $env:USERPROFILE ".cc-notify"
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $line = "{0} [{1}] {2}`r`n" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $PID, $msg
        [System.IO.File]::AppendAllText((Join-Path $dir "hook.log"), $line, [System.Text.UTF8Encoding]::new($false))
    } catch { }
}

# ── 输入 / 输出 ────────────────────────────────────────────────────

function Read-HookInput {
    try {
        $stdin = [Console]::OpenStandardInput()
        $reader = [System.IO.StreamReader]::new($stdin, [System.Text.Encoding]::UTF8)
        $raw = $reader.ReadToEnd()
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        return ($raw | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Write-JsonOut($obj) {
    $json = $obj | ConvertTo-Json -Depth 20 -Compress
    $stdout = [Console]::OpenStandardOutput()
    $writer = [System.IO.StreamWriter]::new($stdout, [System.Text.UTF8Encoding]::new($false))
    $writer.WriteLine($json)
    $writer.Flush()
    $writer.Dispose()
}

function Write-PermissionDecision($data, [string]$choice) {
    $decision = [ordered]@{}
    if ($choice -eq "deny") {
        $decision["behavior"] = "deny"
        $decision["message"] = "用户在 cc-notify 弹窗中拒绝了此操作"
    } else {
        $decision["behavior"] = "allow"
        if ($choice -eq "always") {
            $suggestions = @()
            if ($data.permission_suggestions) { $suggestions = @($data.permission_suggestions) }
            if ($suggestions.Count -gt 0) { $decision["updatedPermissions"] = $suggestions }
        }
    }
    $out = [ordered]@{
        hookSpecificOutput = [ordered]@{
            hookEventName = "PermissionRequest"
            decision      = $decision
        }
    }
    Write-JsonOut $out
}

# ── 预览文本 ────────────────────────────────────────────────────────

function Get-ToolPreview([string]$toolName, $ti) {
    if ($null -eq $ti -or [string]::IsNullOrEmpty($toolName)) { return "" }
    $name = $toolName.ToLowerInvariant()
    if ($name -eq "bash") {
        if ($ti.command) { return ([string]$ti.command).Trim() }
        return ""
    }
    if ($name -eq "read" -or $name -eq "edit" -or $name -eq "write" -or $name -eq "multiedit" -or $name -eq "notebookedit") {
        $fp = [string]$ti.file_path
        if (-not $fp) { $fp = [string]$ti.notebook_path }
        if ($fp) { return "文件: $fp" }
        return ""
    }
    if ($name -eq "webfetch" -or $name -eq "websearch") {
        if ($ti.url) { return [string]$ti.url }
        if ($ti.query) { return [string]$ti.query }
        return ""
    }
    try { return ($ti | ConvertTo-Json -Depth 6) } catch { return [string]$ti }
}

function Format-Preview([string]$text, [int]$width = 66, [int]$maxLines = 14) {
    if ([string]::IsNullOrWhiteSpace($text)) { return @() }
    $out = @()
    $truncated = $false
    foreach ($raw in ($text -split "`r?`n")) {
        $line = $raw.TrimEnd()
        while ($line.Length -gt $width) {
            if ($out.Count -ge $maxLines) { $truncated = $true; break }
            $out += $line.Substring(0, $width)
            $line = $line.Substring($width)
        }
        if ($truncated) { break }
        if ($out.Count -ge $maxLines) { $truncated = $true; break }
        $out += $line
    }
    if ($truncated -and $out.Count -gt 0) {
        $out[$out.Count - 1] = $out[$out.Count - 1] + " ..."
    }
    return $out
}

function Build-PermissionBody($data) {
    $parts = @()
    $ti = $data.tool_input
    if ($ti -and $ti.description) {
        $desc = ([string]$ti.description).Trim()
        if ($desc.Length -gt 120) { $desc = $desc.Substring(0, 117) + "..." }
        $parts += "描述: $desc"
        $parts += ""
    }
    $preview = Get-ToolPreview ([string]$data.tool_name) $ti
    if ($preview) {
        $parts += "预览:"
        foreach ($line in @(Format-Preview $preview)) { $parts += "  $line" }
        $parts += ""
    }
    if ($data.cwd) { $parts += "目录: " + [string]$data.cwd }
    return ($parts -join "`r`n")
}

# ── WinForms 弹窗（仅鼠标点击有效）─────────────────────────────────

function Initialize-WinForms {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()
}

function New-UIFont([single]$size, [bool]$bold = $false) {
    $style = [System.Drawing.FontStyle]::Regular
    if ($bold) { $style = [System.Drawing.FontStyle]::Bold }
    foreach ($name in @("Microsoft YaHei UI", "Microsoft YaHei", "Segoe UI")) {
        try {
            $font = [System.Drawing.Font]::new($name, $size, $style)
            if ($font.Name -eq $name) { return $font }
        } catch { }
    }
    return [System.Drawing.Font]::new([System.Drawing.SystemFonts]::MessageBoxFont.FontFamily, $size, $style)
}

function New-Color([int]$r, [int]$g, [int]$b) {
    return [System.Drawing.Color]::FromArgb($r, $g, $b)
}

function Invoke-NotifySound([string]$kind = "Exclamation") {
    if (-not $script:Config.sound) { return }
    try {
        if ($kind -eq "Exclamation") { [System.Media.SystemSounds]::Exclamation.Play() }
        else { [System.Media.SystemSounds]::Asterisk.Play() }
    } catch { }
}

function Show-PermissionDialog($data) {
    Initialize-WinForms
    $script:CCChoice = $null

    $tool = [string]$data.tool_name
    $suggestions = @()
    if ($data.permission_suggestions) { $suggestions = @($data.permission_suggestions) }
    $hasAlways = ($suggestions.Count -gt 0)

    $pad = 18
    $width = 560
    $inner = $width - 2 * $pad

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "cc-notify - 需要确认权限"
    $form.TopMost = $true
    $form.ShowInTaskbar = $true
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.KeyPreview = $true
    $form.BackColor = New-Color 250 250 250

    $fontTitle = New-UIFont 13 $true
    $fontBody = New-UIFont 10 $false
    $fontBtn = New-UIFont 10 $true

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = "$tool - 需要确认权限"
    $lblTitle.Font = $fontTitle
    $lblTitle.AutoSize = $false
    $lblTitle.Left = $pad
    $lblTitle.Top = $pad
    $lblTitle.Width = $inner
    $lblTitle.Height = 32
    $form.Controls.Add($lblTitle)

    $bodyText = Build-PermissionBody $data
    $txtBody = New-Object System.Windows.Forms.TextBox
    $txtBody.Multiline = $true
    $txtBody.ReadOnly = $true
    $txtBody.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtBody.BackColor = [System.Drawing.Color]::White
    $txtBody.Font = $fontBody
    $txtBody.Text = $bodyText
    $txtBody.Left = $pad
    $txtBody.Top = $pad + 34
    $txtBody.Width = $inner
    $measureSize = [System.Drawing.Size]::new(($inner - 16), 0)
    $measured = [System.Windows.Forms.TextRenderer]::MeasureText($bodyText, $fontBody, $measureSize, [System.Windows.Forms.TextFormatFlags]::WordBreak)
    $textH = [Math]::Max($measured.Height + 16, 90)
    if ($textH -gt 330) {
        $textH = 330
        $txtBody.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    }
    $txtBody.Height = $textH
    $txtBody.TabStop = $false
    $form.Controls.Add($txtBody)

    # 按钮：TabStop=false，键盘不会聚焦或触发
    $buttons = @()
    $buttons += @{ Text = "允许本次"; Value = "allow_once"; Back = (New-Color 37 99 235); Fore = (New-Color 255 255 255) }
    if ($hasAlways) {
        $buttons += @{ Text = "始终允许"; Value = "always"; Back = (New-Color 229 231 235); Fore = (New-Color 31 41 55) }
    }
    $buttons += @{ Text = "拒绝"; Value = "deny"; Back = (New-Color 220 38 38); Fore = (New-Color 255 255 255) }

    $btnW = 116
    $btnH = 38
    $gap = 10
    $totalW = $buttons.Count * $btnW + ($buttons.Count - 1) * $gap
    $left = $width - $pad - $totalW
    $top = $txtBody.Top + $txtBody.Height + $pad

    foreach ($b in $buttons) {
        $btn = New-Object System.Windows.Forms.Button
        $btn.Text = $b.Text
        $btn.Tag = $b.Value
        $btn.Font = $fontBtn
        $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btn.FlatAppearance.BorderSize = 0
        $btn.BackColor = $b.Back
        $btn.ForeColor = $b.Fore
        $btn.Left = $left
        $btn.Top = $top
        $btn.Width = $btnW
        $btn.Height = $btnH
        $btn.TabStop = $false
        $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
        $btn.Add_Click({
            param($sender, $ea)
            $script:CCChoice = [string]$sender.Tag
            $script:CCForm.Close()
        })
        $form.Controls.Add($btn)
        $left += $btnW + $gap
    }

    $form.ClientSize = [System.Drawing.Size]::new($width, ($top + $btnH + $pad))

    # 键盘只吞掉 Enter / 空格 / Esc，避免键盘乱按误触按钮
    $form.Add_KeyDown({
        param($sender, $e)
        if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter -or
            $e.KeyCode -eq [System.Windows.Forms.Keys]::Space -or
            $e.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
            $e.SuppressKeyPress = $true
            $e.Handled = $true
        }
    })

    $timer = New-Object System.Windows.Forms.Timer
    $timeoutSec = [int]$script:Config.dialog_timeout_seconds
    if ($timeoutSec -gt 0) {
        $timer.Interval = [Math]::Min($timeoutSec * 1000, 2147480000)
        $timer.Add_Tick({ $script:CCForm.Close() })  # 超时 = 不干预，退回终端原生确认
    }

    $script:CCForm = $form
    $script:CCTimer = $timer

    $form.Add_Shown({
        $script:CCForm.Activate()
        $script:CCForm.BringToFront()
        Invoke-NotifySound "Exclamation"
        if ($script:CCTimer.Interval -gt 0) { $script:CCTimer.Start() }
    })
    $form.Add_FormClosed({
        try { $script:CCTimer.Stop() } catch { }
    })

    [void]$form.ShowDialog()

    try { $form.Dispose() } catch { }
    $script:CCForm = $null
    return $script:CCChoice
}

function Show-NotificationDialog($data) {
    Initialize-WinForms

    $nt = [string]$data.notification_type
    $headline = "Claude Code 通知"
    $body = [string]$data.message
    if ($nt -eq "idle_prompt") {
        $headline = "Claude 正在等待你的输入"
        $body = "Claude 已完成当前回复，请回到终端继续。"
    } elseif ($nt -eq "permission_prompt") {
        $headline = "Claude 正在等待你的确认"
        $body = "请在终端中处理权限确认。"
    }
    if ($data.cwd) { $body += "`r`n`r`n目录: " + [string]$data.cwd }

    $pad = 18
    $width = 440
    $inner = $width - 2 * $pad

    $form = New-Object System.Windows.Forms.Form
    $form.Text = "cc-notify - 提醒"
    $form.TopMost = $true
    $form.ShowInTaskbar = $true
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $form.MaximizeBox = $false
    $form.MinimizeBox = $false
    $form.KeyPreview = $true
    $form.BackColor = New-Color 250 250 250

    $fontTitle = New-UIFont 13 $true
    $fontBody = New-UIFont 10 $false
    $fontBtn = New-UIFont 10 $true

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = $headline
    $lblTitle.Font = $fontTitle
    $lblTitle.AutoSize = $false
    $lblTitle.Left = $pad
    $lblTitle.Top = $pad
    $lblTitle.Width = $inner
    $lblTitle.Height = 32
    $form.Controls.Add($lblTitle)

    $txtBody = New-Object System.Windows.Forms.TextBox
    $txtBody.Multiline = $true
    $txtBody.ReadOnly = $true
    $txtBody.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtBody.BackColor = [System.Drawing.Color]::White
    $txtBody.Font = $fontBody
    $txtBody.Text = $body
    $txtBody.Left = $pad
    $txtBody.Top = $pad + 34
    $txtBody.Width = $inner
    $measureSize = [System.Drawing.Size]::new(($inner - 16), 0)
    $measured = [System.Windows.Forms.TextRenderer]::MeasureText($body, $fontBody, $measureSize, [System.Windows.Forms.TextFormatFlags]::WordBreak)
    $txtBody.Height = [Math]::Min([Math]::Max($measured.Height + 16, 70), 260)
    $txtBody.TabStop = $false
    $form.Controls.Add($txtBody)

    $btn = New-Object System.Windows.Forms.Button
    $btn.Text = "知道了"
    $btn.Font = $fontBtn
    $btn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btn.FlatAppearance.BorderSize = 0
    $btn.BackColor = New-Color 37 99 235
    $btn.ForeColor = New-Color 255 255 255
    $btn.Width = 116
    $btn.Height = 38
    $btn.Left = $width - $pad - 116
    $btn.Top = $txtBody.Top + $txtBody.Height + $pad
    $btn.TabStop = $false
    $btn.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btn.Add_Click({
        param($sender, $ea)
        $script:CCForm.Close()
    })
    $form.Controls.Add($btn)

    $form.ClientSize = [System.Drawing.Size]::new($width, ($btn.Top + $btn.Height + $pad))

    $form.Add_KeyDown({
        param($sender, $e)
        if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter -or
            $e.KeyCode -eq [System.Windows.Forms.Keys]::Space -or
            $e.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
            $e.SuppressKeyPress = $true
            $e.Handled = $true
        }
    })

    $timer = New-Object System.Windows.Forms.Timer
    $timeoutSec = [int]$script:Config.notification_timeout_seconds
    if ($timeoutSec -gt 0) {
        $timer.Interval = [Math]::Min($timeoutSec * 1000, 2147480000)
        $timer.Add_Tick({ $script:CCForm.Close() })
    }

    $script:CCForm = $form
    $script:CCTimer = $timer

    $form.Add_Shown({
        $script:CCForm.Activate()
        $script:CCForm.BringToFront()
        Invoke-NotifySound "Asterisk"
        if ($script:CCTimer.Interval -gt 0) { $script:CCTimer.Start() }
    })
    $form.Add_FormClosed({
        try { $script:CCTimer.Stop() } catch { }
    })

    [void]$form.ShowDialog()

    try { $form.Dispose() } catch { }
    $script:CCForm = $null
}

# ── 弹窗互斥（多个请求时不叠窗）────────────────────────────────────

function Lock-Dialog([int]$waitMs) {
    if ($null -eq $script:Mutex) { return $true }
    try {
        return $script:Mutex.WaitOne($waitMs)
    } catch [System.Threading.AbandonedMutexException] {
        return $true
    } catch {
        return $true
    }
}

function Unlock-Dialog {
    try {
        if ($null -ne $script:Mutex) { $script:Mutex.ReleaseMutex() }
    } catch { }
}

# ── 入口 ────────────────────────────────────────────────────────────

function Invoke-Main {
    $script:Config = Get-Config
    $data = Read-HookInput
    if ($null -eq $data) { return }

    $eventName = [string]$data.hook_event_name
    Write-DebugLog ("event={0} tool={1} type={2}" -f $eventName, [string]$data.tool_name, [string]$data.notification_type)

    try {
        $script:Mutex = [System.Threading.Mutex]::new($false, "Local\cc-notify-dialog")
    } catch {
        $script:Mutex = $null
    }

    if ($eventName -eq "PermissionRequest") {
        $tool = [string]$data.tool_name
        if (@($script:Config.ignored_tools) -contains $tool) { return }

        $choice = $null
        if ($Simulate) {
            $choice = $Simulate
        } elseif (Lock-Dialog 540000) {
            try { $choice = Show-PermissionDialog $data }
            finally { Unlock-Dialog }
        }

        if ($choice -eq "allow_once" -or $choice -eq "always" -or $choice -eq "deny") {
            Write-PermissionDecision $data $choice
            Write-DebugLog ("decision=" + $choice)
        } else {
            Write-DebugLog "no decision (dialog closed or timed out) -> fallback to terminal"
        }
        return
    }

    if ($eventName -eq "Notification") {
        $nt = [string]$data.notification_type
        if ($nt -eq "idle_prompt") {
            if (-not $script:Config.notify_idle) { return }
        } elseif ($nt -eq "permission_prompt") {
            if (-not $script:Config.notify_permission_fallback) { return }
        } else {
            return
        }
        if ($Simulate) { return }
        # 权限弹窗正开着（拿不到锁）就不打扰
        if (Lock-Dialog 0) {
            try { Show-NotificationDialog $data }
            finally { Unlock-Dialog }
        }
        return
    }
}

try {
    Invoke-Main
} catch {
    Write-DebugLog ("ERROR: " + $_.Exception.Message)
}
