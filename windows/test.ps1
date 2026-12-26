<#
cc-notify 弹窗测试脚本 — 用模拟的 hook 输入调用 hook.ps1，验证弹窗和返回值

用法:
  powershell -NoProfile -ExecutionPolicy Bypass -File test.ps1 -Mode permission
  powershell -NoProfile -ExecutionPolicy Bypass -File test.ps1 -Mode notify
#>

param(
    [string]$Mode = "permission"
)

$hook = Join-Path $PSScriptRoot "hook.ps1"

if ($Mode -eq "notify") {
    $json = @'
{
  "hook_event_name": "Notification",
  "session_id": "test",
  "cwd": "C:/Users/example/project",
  "message": "Claude is waiting for your input",
  "notification_type": "idle_prompt"
}
'@
} else {
    $json = @'
{
  "hook_event_name": "PermissionRequest",
  "session_id": "test",
  "cwd": "C:/Users/example/project",
  "tool_name": "Bash",
  "tool_use_id": "toolu_test",
  "tool_input": { "command": "rm -rf build && npm run build", "description": "清理并重新构建项目" },
  "permission_suggestions": [
    { "type": "addRules", "rules": [ { "toolName": "Bash", "ruleContent": "npm run build" } ], "behavior": "allow", "destination": "localSettings" }
  ]
}
'@
}

Write-Host "正在弹出测试窗口（$Mode）..."

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = "powershell.exe"
$psi.Arguments = '-NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File "' + $hook + '"'
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.CreateNoWindow = $true

$p = [System.Diagnostics.Process]::Start($psi)
$bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
$p.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
$p.StandardInput.BaseStream.Flush()
$p.StandardInput.Close()

# hook 输出是 UTF-8；PowerShell 5.1 的 ProcessStartInfo 没有
# RedirectStandardOutputEncoding，所以从 BaseStream 按 UTF-8 读取
$p.WaitForExit()
$reader = [System.IO.StreamReader]::new($p.StandardOutput.BaseStream, [System.Text.Encoding]::UTF8)
$out = $reader.ReadToEnd()

Write-Host ""
Write-Host "--- hook 输出 (stdout) ---"
if ([string]::IsNullOrWhiteSpace($out)) {
    Write-Host "(无输出 = 不干预，退回终端原生确认)"
} else {
    Write-Host $out.Trim()
}
