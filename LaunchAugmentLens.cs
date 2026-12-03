using System;
using System.Diagnostics;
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
                var powershell = Path.Combine(Environment.SystemDirectory,
                    @"WindowsPowerShell\v1.0\powershell.exe");
                var script = Path.Combine(folder, "AugmentLens.ps1");
                if (!File.Exists(script)) throw new FileNotFoundException("AugmentLens.ps1 파일이 필요해요.");
                var start = new ProcessStartInfo(powershell, "-NoLogo -NoProfile -STA -File \"" + script + "\"");
                start.WorkingDirectory = folder;
                start.UseShellExecute = false;
                start.CreateNoWindow = true;
                using (var process = Process.Start(start))
                {
                    process.WaitForExit();
                    if (process.ExitCode == 0) return 0;
                    throw new InvalidOperationException("실행 오류 코드 " + process.ExitCode);
                }
            }
            catch (Exception error)
            {
                MessageBox.Show(error.Message, Title, MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return 1;
            }
        }
    }
}
