using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

internal static class LaunchAugmentLens
{
    private const string Title = "Seanergy";

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr FindWindow(string className, string windowName);

    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr window);

    [DllImport("user32.dll")]
    private static extern bool ShowWindow(IntPtr window, int command);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr window);

    [STAThread]
    private static int Main()
    {
        bool firstInstance;
        using (var instance = new Mutex(true, @"Local\AugmentLens.Desktop", out firstInstance))
        {
            if (!firstInstance)
            {
                var window = FindWindow(null, Title);
                if (window != IntPtr.Zero)
                {
                    if (IsIconic(window)) ShowWindow(window, 9);
                    SetForegroundWindow(window);
                }
                return 0;
            }

            try
            {
                var folder = AppDomain.CurrentDomain.BaseDirectory;
                if (!File.Exists(Path.Combine(folder, "current-version.txt")))
                    return RunApplication(folder, false);

                using (var updater = new SeanergyUpdater(folder))
                {
                    var previous = updater.CurrentVersion;
                    if (previous == null) throw new InvalidDataException("설치된 Seanergy 버전을 확인할 수 없어요.");

                    var active = previous;
                    try
                    {
                        var release = updater.FindUpdateAsync(previous).GetAwaiter().GetResult();
                        if (release != null)
                        {
                            ShowUpdate(updater, release);
                            active = release.Version;
                        }
                    }
                    catch (Exception error)
                    {
                        Trace.WriteLine(error);
                    }

                    var startup = Stopwatch.StartNew();
                    try
                    {
                        return RunApplication(updater.PayloadFolder(active), true);
                    }
                    catch (Exception error)
                    {
                        if (active == previous || startup.Elapsed > TimeSpan.FromSeconds(15)) throw;

                        Trace.WriteLine(error);
                        try { updater.RollBack(previous, active); }
                        catch (Exception rollbackError) { Trace.WriteLine(rollbackError); }
                        return RunApplication(updater.PayloadFolder(previous), true);
                    }
                }
            }
            catch (Exception error)
            {
                MessageBox.Show(error.Message, Title, MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return 1;
            }
        }
    }

    private static void ShowUpdate(SeanergyUpdater updater, SeanergyUpdater.Release release)
    {
        Exception failure = null;
        using (var dialog = new Form
        {
            Text = "Seanergy 업데이트",
            ClientSize = new Size(320, 84),
            FormBorderStyle = FormBorderStyle.FixedDialog,
            StartPosition = FormStartPosition.CenterScreen,
            ControlBox = false
        })
        {
            dialog.Controls.Add(new Label
            {
                Text = "Seanergy v" + release.Version + " 설치 중",
                AutoSize = true,
                Location = new Point(16, 14)
            });
            dialog.Controls.Add(new ProgressBar
            {
                Style = ProgressBarStyle.Marquee,
                Bounds = new Rectangle(16, 42, 288, 16)
            });
            dialog.Shown += async (sender, args) =>
            {
                try
                {
                    await updater.InstallAsync(release);
                }
                catch (Exception error)
                {
                    failure = error;
                }
                finally
                {
                    dialog.Close();
                }
            };
            dialog.ShowDialog();
        }
        if (failure != null) throw new InvalidOperationException("Seanergy update failed.", failure);
    }

    private static int RunApplication(string folder, bool packaged)
    {
        var script = Path.Combine(folder, "AugmentLens.ps1");
        if (!File.Exists(script)) throw new FileNotFoundException("AugmentLens.ps1 파일이 필요해요.");

        var powershell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        // Packaged scripts can inherit the ZIP's download mark when extracted by Explorer.
        var policy = packaged ? " -ExecutionPolicy Bypass" : "";
        var start = new ProcessStartInfo(powershell, "-NoLogo -NoProfile -STA" + policy + " -File \"" + script + "\"")
        {
            WorkingDirectory = folder,
            UseShellExecute = false,
            CreateNoWindow = true
        };
        using (var process = Process.Start(start))
        {
            process.WaitForExit();
            if (process.ExitCode == 0) return 0;
            throw new InvalidOperationException("실행 오류 코드 " + process.ExitCode);
        }
    }
}
