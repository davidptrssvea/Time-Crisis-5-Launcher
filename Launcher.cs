using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

internal static class Launcher
{
    [DllImport("user32.dll")]
    private static extern bool AllowSetForegroundWindow(int processId);

    [STAThread]
    private static void Main(string[] args)
    {
        try
        {
            string root = AppDomain.CurrentDomain.BaseDirectory;
            string script = Path.Combine(root, "tc5-menu.ps1");
            string powershell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            if (!File.Exists(script)) throw new FileNotFoundException("Missing launcher script: " + script, script);
            bool direct = Array.Exists(args, arg =>
                String.Equals(arg, "--no-launcher", StringComparison.OrdinalIgnoreCase) ||
                String.Equals(arg, "--skip-launcher", StringComparison.OrdinalIgnoreCase));
            bool settings = Array.Exists(args, arg => String.Equals(arg, "--settings", StringComparison.OrdinalIgnoreCase));
            string mode = direct ? " -StartMode Play" : settings ? " -StartMode Settings" : "";
            var start = new ProcessStartInfo(powershell)
            {
                Arguments = "-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -STA -File \"" + script + "\"" + mode,
                WorkingDirectory = root,
                UseShellExecute = false,
                CreateNoWindow = true
            };
            using (Process child = Process.Start(start))
            {
                if (child != null) AllowSetForegroundWindow(child.Id);
            }
        }
        catch (Exception error)
        {
            MessageBox.Show(error.Message, "Time Crisis 5", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}
