@echo off
rem Build cc-notify-setup.exe (single-file Windows installer) using the built-in .NET Framework 4 csc.exe.
rem Output: ..\dist\cc-notify-setup.exe
setlocal
set "WIN=%~dp0"
set "ROOT=%~dp0.."
set "CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if not exist "%CSC%" set "CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe"
if not exist "%CSC%" (
  echo [build] csc.exe not found - .NET Framework 4 is required.
  exit /b 1
)
if not exist "%ROOT%\dist" mkdir "%ROOT%\dist"
"%CSC%" /nologo /target:winexe /codepage:65001 /out:"%ROOT%\dist\cc-notify-setup.exe" ^
  /r:System.dll /r:System.Core.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll ^
  /resource:"%WIN%hook.ps1",cc-notify.hook.ps1 ^
  /resource:"%WIN%install.ps1",cc-notify.install.ps1 ^
  "%WIN%setup\Setup.cs"
if errorlevel 1 (
  echo [build] FAILED
  exit /b 1
)
echo [build] OK: %ROOT%\dist\cc-notify-setup.exe
endlocal
