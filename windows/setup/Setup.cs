// cc-notify Windows 安装器（单文件 exe）
// 内嵌 hook.ps1 + install.ps1，双击后可一键安装/卸载，不需要懂命令行。
// 也支持静默命令行模式：
//   cc-notify-setup.exe /install
//   cc-notify-setup.exe /uninstall
// 由 windows\build-exe.cmd 用系统自带的 csc.exe 编译。

using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

namespace CcNotifySetup
{
    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            if (args.Length > 0)
            {
                // 兼容 /install、-install、--install；Git Bash (MSYS) 会把开头的 / 转成
                // 类似 "C:/Program Files/Git/uninstall" 的路径，所以用结尾匹配。
                // 注意 "uninstall" 以 "install" 结尾，先判断 uninstall。
                string a = args[0].ToLowerInvariant().TrimEnd('/');
                string output;
                if (a.EndsWith("uninstall"))
                    return RunPowerShell(true, out output) ? 0 : 1;
                if (a.EndsWith("install"))
                    return RunPowerShell(false, out output) ? 0 : 1;
                return 2; // 未知参数：不打开界面，直接退出
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new SetupForm());
            return 0;
        }

        // 把内嵌的 hook.ps1 / install.ps1 解包到临时目录，返回目录路径
        private static string ExtractScripts()
        {
            string dir = Path.Combine(Path.GetTempPath(), "cc-notify-setup-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            Extract("cc-notify.hook.ps1", Path.Combine(dir, "hook.ps1"));
            Extract("cc-notify.install.ps1", Path.Combine(dir, "install.ps1"));
            return dir;
        }

        private static void Extract(string resName, string dest)
        {
            using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(resName))
            {
                if (s == null) throw new Exception("内嵌资源缺失: " + resName);
                using (FileStream fs = File.Create(dest)) s.CopyTo(fs);
            }
        }

        // 调用 PowerShell 执行 install.ps1（或 -Uninstall）
        internal static bool RunPowerShell(bool uninstall, out string output)
        {
            string dir = null;
            output = "";
            try
            {
                dir = ExtractScripts();
                string script = Path.Combine(dir, "install.ps1");
                string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                                         @"WindowsPowerShell\v1.0\powershell.exe");
                if (!File.Exists(ps)) ps = "powershell.exe";

                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = ps;
                psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\"" +
                                (uninstall ? " -Uninstall" : "");
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                psi.StandardOutputEncoding = System.Text.Encoding.Default;
                psi.StandardErrorEncoding = System.Text.Encoding.Default;

                using (Process p = Process.Start(psi))
                {
                    string o = p.StandardOutput.ReadToEnd();
                    string e = p.StandardError.ReadToEnd();
                    p.WaitForExit();
                    output = string.IsNullOrWhiteSpace(o) ? e : o + e;
                    return p.ExitCode == 0;
                }
            }
            catch (Exception ex)
            {
                output = ex.Message;
                return false;
            }
            finally
            {
                try { if (dir != null && Directory.Exists(dir)) Directory.Delete(dir, true); } catch { }
            }
        }

        internal static bool IsInstalled()
        {
            try
            {
                string home = Environment.GetEnvironmentVariable("USERPROFILE");
                if (string.IsNullOrEmpty(home)) home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                string settings = Path.Combine(home, @".claude\settings.json");
                if (!File.Exists(settings)) return false;
                return File.ReadAllText(settings).IndexOf("cc-notify", StringComparison.OrdinalIgnoreCase) >= 0;
            }
            catch
            {
                return false;
            }
        }
    }

    internal sealed class SetupForm : Form
    {
        private Label lblState;
        private Button btnInstall;
        private Button btnUninstall;
        private Button btnClose;
        private TextBox txtLog;

        public SetupForm()
        {
            Font baseFont = new Font("Microsoft YaHei UI", 9.5f);
            Text = "cc-notify 安装程序";
            Font = baseFont;
            ClientSize = new Size(540, 372);
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = Color.FromArgb(250, 250, 250);

            Label lblTitle = new Label();
            lblTitle.Text = "cc-notify — Claude Code 权限确认弹窗";
            lblTitle.Font = new Font(baseFont.FontFamily, 13f, FontStyle.Bold);
            lblTitle.SetBounds(18, 14, 504, 32);
            Controls.Add(lblTitle);

            Label lblDesc = new Label();
            lblDesc.Text = "为 Windows 终端里的 Claude Code 增加置顶确认弹窗：Claude 请求权限时\r\n" +
                           "点一下弹窗即可继续，不用切回终端；空闲等待输入时也会弹提醒。";
            lblDesc.SetBounds(18, 52, 504, 42);
            Controls.Add(lblDesc);

            lblState = new Label();
            lblState.SetBounds(18, 104, 504, 22);
            Controls.Add(lblState);

            btnInstall = new Button();
            btnInstall.Text = "安装 / 重新安装";
            btnInstall.SetBounds(18, 136, 160, 38);
            btnInstall.FlatStyle = FlatStyle.Flat;
            btnInstall.FlatAppearance.BorderSize = 0;
            btnInstall.BackColor = Color.FromArgb(37, 99, 235);
            btnInstall.ForeColor = Color.White;
            btnInstall.Click += delegate { DoWork(false); };
            Controls.Add(btnInstall);

            btnUninstall = new Button();
            btnUninstall.Text = "卸载";
            btnUninstall.SetBounds(190, 136, 100, 38);
            btnUninstall.FlatStyle = FlatStyle.Flat;
            btnUninstall.FlatAppearance.BorderSize = 0;
            btnUninstall.BackColor = Color.FromArgb(229, 231, 235);
            btnUninstall.ForeColor = Color.FromArgb(31, 41, 55);
            btnUninstall.Click += delegate { DoWork(true); };
            Controls.Add(btnUninstall);

            btnClose = new Button();
            btnClose.Text = "关闭";
            btnClose.SetBounds(422, 136, 100, 38);
            btnClose.FlatStyle = FlatStyle.Flat;
            btnClose.FlatAppearance.BorderSize = 0;
            btnClose.BackColor = Color.FromArgb(229, 231, 235);
            btnClose.ForeColor = Color.FromArgb(31, 41, 55);
            btnClose.Click += delegate { Close(); };
            Controls.Add(btnClose);

            Label lblLog = new Label();
            lblLog.Text = "安装日志：";
            lblLog.SetBounds(18, 186, 504, 18);
            Controls.Add(lblLog);

            txtLog = new TextBox();
            txtLog.Multiline = true;
            txtLog.ReadOnly = true;
            txtLog.ScrollBars = ScrollBars.Vertical;
            txtLog.BackColor = Color.White;
            txtLog.SetBounds(18, 206, 504, 150);
            Controls.Add(txtLog);

            UpdateState();
        }

        private void UpdateState()
        {
            lblState.Text = Program.IsInstalled()
                ? "当前状态：已安装（新的 claude 会话生效）"
                : "当前状态：未安装";
        }

        private void DoWork(bool uninstall)
        {
            btnInstall.Enabled = false;
            btnUninstall.Enabled = false;
            btnClose.Enabled = false;
            lblState.Text = uninstall ? "正在卸载..." : "正在安装...";
            Refresh();
            Application.DoEvents();

            string output;
            bool ok = Program.RunPowerShell(uninstall, out output);
            txtLog.Text = output.Replace("\n", "\r\n").Replace("\r\r\n", "\r\n");

            if (ok)
            {
                lblState.Text = uninstall ? "卸载完成" : "安装完成";
                MessageBox.Show(this,
                    uninstall
                        ? "已卸载 cc-notify，Claude Code 恢复终端原生确认。\r\n（~/.cc-notify 目录与 ~/.cc-notify.json 配置保留，可手动删除）"
                        : "安装完成！\r\n\r\n现在新开一个终端运行 claude 即生效：\r\n  - Claude 请求权限时 → 弹出三按钮确认窗，点一下即可\r\n  - Claude 空闲等待输入时 → 弹出提醒窗",
                    "cc-notify", MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
            else
            {
                lblState.Text = uninstall ? "卸载失败" : "安装失败";
                MessageBox.Show(this, "操作失败：\r\n" + output, "cc-notify", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }

            UpdateState();
            btnInstall.Enabled = true;
            btnUninstall.Enabled = true;
            btnClose.Enabled = true;
        }
    }
}
