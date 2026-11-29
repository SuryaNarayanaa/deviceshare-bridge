using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using System.Xml.Serialization;
using Microsoft.Win32;

[assembly: AssemblyTitle("DeviceShare Bridge")]
[assembly: AssemblyProduct("DeviceShare Bridge")]
[assembly: AssemblyVersion("0.1.0.0")]
[assembly: AssemblyFileVersion("0.1.0.0")]

namespace DeviceShare
{
    public sealed class Settings
    {
        public string SshHost = "";
        public string KdeDevice = "";
        public string AndroidSerial = "";
        public bool FileSync;
    }

    internal static class Program
    {
        internal const string Guide = "https://github.com/SuryaNarayanaa/deviceshare-bridge#readme";
        internal static readonly string Home = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DeviceShareBridgeApp");
        internal static readonly string Shared = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "DeviceShare", "Shared");
        internal static readonly string Log = Path.Combine(Home, "bridge.log");
        private static readonly string Config = Path.Combine(Home, "settings.xml");
        private static readonly string ProcessKey = @"Local\DeviceShareBridgeApp." + WindowsIdentity.GetCurrent().User.Value;
        private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        private const string RunName = "DeviceShare Bridge";

        [STAThread]
        private static int Main(string[] args)
        {
            try
            {
                if (args.Length == 1 && args[0] == "--worker")
                    return RunWorker();
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new ControlPanel());
                return 0;
            }
            catch (Exception error)
            {
                if (args.Length == 1 && args[0] == "--worker")
                    WriteLog("Worker failed: " + error.Message);
                else
                    MessageBox.Show(error.Message, "DeviceShare Bridge", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }

        internal static Settings Load()
        {
            if (!File.Exists(Config)) return new Settings();
            using (var stream = File.OpenRead(Config))
                return (Settings)new XmlSerializer(typeof(Settings)).Deserialize(stream);
        }

        internal static void Save(Settings settings)
        {
            Validate(settings);
            Directory.CreateDirectory(Home);
            string temporary = Config + ".new";
            using (var stream = File.Create(temporary))
                new XmlSerializer(typeof(Settings)).Serialize(stream, settings);
            if (File.Exists(Config)) File.Replace(temporary, Config, null);
            else File.Move(temporary, Config);
        }

        private static void Validate(Settings settings)
        {
            if (settings.SshHost.Length != 0 && !Regex.IsMatch(settings.SshHost, @"\A[A-Za-z0-9_][A-Za-z0-9_.@-]*\z"))
                throw new InvalidOperationException("Enter an SSH alias or user@host.");
            if (settings.KdeDevice.Length != 0 && !Regex.IsMatch(settings.KdeDevice, @"\A[A-Za-z0-9_-]+\z"))
                throw new InvalidOperationException("Enter a KDE Connect device ID, as listed by kdeconnect-cli -l.");
            if (settings.AndroidSerial.Length != 0 && !Regex.IsMatch(settings.AndroidSerial, @"\A[A-Za-z0-9_.-]+\z"))
                throw new InvalidOperationException("Enter the Android hardware serial for the optional scrcpy receiver.");
            if (!settings.FileSync && settings.SshHost.Length == 0 &&
                settings.KdeDevice.Length == 0 && settings.AndroidSerial.Length == 0)
                throw new InvalidOperationException("Configure a clipboard destination, scrcpy, or file sync.");
        }

        internal static bool IsRunning()
        {
            Mutex instance;
            if (!Mutex.TryOpenExisting(ProcessKey + ".worker", out instance)) return false;
            instance.Dispose();
            return true;
        }

        internal static void Stop()
        {
            EventWaitHandle signal;
            if (!EventWaitHandle.TryOpenExisting(ProcessKey + ".stop", out signal)) return;
            using (signal) signal.Set();
        }

        internal static bool StartsAtSignIn()
        {
            using (var key = Registry.CurrentUser.OpenSubKey(RunKey))
                return key != null && key.GetValue(RunName) != null;
        }

        internal static void ConfigureStartup(bool enabled)
        {
            using (var key = Registry.CurrentUser.CreateSubKey(RunKey))
            {
                if (!enabled)
                {
                    key.DeleteValue(RunName, false);
                    return;
                }
                string installed = Path.Combine(Home, "DeviceShare.exe");
                string current = Application.ExecutablePath;
                if (!String.Equals(current, installed, StringComparison.OrdinalIgnoreCase))
                    File.Copy(current, installed, true);
                key.SetValue(RunName, Quote(installed) + " --worker", RegistryValueKind.String);
            }
        }

        internal static void Start()
        {
            Process.Start(new ProcessStartInfo(Application.ExecutablePath, "--worker") { UseShellExecute = false }).Dispose();
        }

        private static string Quote(string path) { return "\"" + path + "\""; }

        private static void Unpack(string name)
        {
            using (var input = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
            using (var output = File.Create(Path.Combine(Home, name)))
                input.CopyTo(output);
        }

        private static int RunWorker()
        {
            bool firstWorker;
            using (var instance = new Mutex(true, ProcessKey + ".worker", out firstWorker))
            {
                if (!firstWorker) return 0;
                Settings settings = Load();
                Validate(settings);
                Directory.CreateDirectory(Home);
                if (File.Exists(Log) && new FileInfo(Log).Length > 65536) File.Delete(Log);
                AttachJob();
                string userPath = Environment.GetEnvironmentVariable("Path", EnvironmentVariableTarget.User);
                string machinePath = Environment.GetEnvironmentVariable("Path", EnvironmentVariableTarget.Machine);
                string platformTools = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Android", "Sdk", "platform-tools");
                Environment.SetEnvironmentVariable("Path", Environment.GetEnvironmentVariable("Path") + ";" + machinePath + ";" + userPath + ";" + platformTools);
                Unpack("Sync-Clipboard.ps1");
                Unpack("Receive-AndroidClipboard.ps1");
                var clipboard = new Relay("Clipboard", settings.SshHost.Length != 0 || settings.KdeDevice.Length != 0,
                    PowerShell(), "-File " + Quote(Path.Combine(Home, "Sync-Clipboard.ps1")) +
                    OptionalArgument("SshHost", settings.SshHost) + OptionalArgument("KdeDevice", settings.KdeDevice));
                var android = new Relay("Android via scrcpy", settings.AndroidSerial.Length != 0,
                    PowerShell(), "-File " + Quote(Path.Combine(Home, "Receive-AndroidClipboard.ps1")) +
                    OptionalArgument("Serial", settings.AndroidSerial));
                var files = new Relay("Syncthing", settings.FileSync, "syncthing.exe",
                    "serve --no-browser --no-restart --no-upgrade --no-console --gui-address=127.0.0.1:8384 --home=" +
                    Quote(Path.Combine(Home, "Syncthing")));
                if (settings.FileSync) Directory.CreateDirectory(Shared);
                using (var stop = new EventWaitHandle(false, EventResetMode.ManualReset, ProcessKey + ".stop"))
                {
                    WriteLog("Started.");
                    do
                    {
                        clipboard.Check();
                        android.Check();
                        files.Check();
                    } while (!stop.WaitOne(TimeSpan.FromSeconds(5)));
                    WriteLog("Stopped.");
                }
                return 0;
            }
        }

        private static string OptionalArgument(string name, string value)
        {
            return value.Length == 0 ? "" : " -" + name + " " + Quote(value);
        }

        private static string PowerShell()
        {
            return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                @"WindowsPowerShell\v1.0\powershell.exe");
        }

        private static void WriteLog(string message)
        {
            Directory.CreateDirectory(Home);
            if (File.Exists(Log) && new FileInfo(Log).Length > 65536) File.Delete(Log);
            File.AppendAllText(Log, DateTimeOffset.Now.ToString("u") + " " + message + Environment.NewLine);
        }

        private sealed class Relay
        {
            private readonly string name, executable, arguments;
            private readonly bool enabled;
            private Process child;
            private string lastLaunchError;

            internal Relay(string name, bool enabled, string executable, string arguments)
            {
                this.name = name;
                this.enabled = enabled;
                this.executable = executable;
                this.arguments = executable.EndsWith("powershell.exe", StringComparison.OrdinalIgnoreCase)
                    ? "-NoProfile -NonInteractive -STA -ExecutionPolicy RemoteSigned " + arguments : arguments;
            }

            internal void Check()
            {
                if (!enabled) return;
                if (child != null)
                {
                    if (!child.HasExited) return;
                    WriteLog(name + " exited with code " + child.ExitCode + ". Retrying.");
                    child.Dispose();
                    child = null;
                }
                try
                {
                    child = Process.Start(new ProcessStartInfo(executable, arguments) {
                        WorkingDirectory = Home,
                        UseShellExecute = false,
                        CreateNoWindow = true,
                        RedirectStandardOutput = true,
                        RedirectStandardError = true
                    });
                    // Drain streams without writing clipboard text or peer details to disk.
                    child.OutputDataReceived += delegate { };
                    child.ErrorDataReceived += delegate { };
                    child.BeginOutputReadLine();
                    child.BeginErrorReadLine();
                    lastLaunchError = null;
                    WriteLog(name + " launched.");
                }
                catch (System.ComponentModel.Win32Exception error)
                {
                    if (lastLaunchError != error.Message)
                    {
                        lastLaunchError = error.Message;
                        WriteLog(name + " could not start. " + lastLaunchError);
                    }
                }
            }
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct JobLimits
        {
            public long ProcessTime, JobTime;
            public uint Flags;
            public UIntPtr MinWorkingSet, MaxWorkingSet;
            public uint ActiveProcessLimit;
            public UIntPtr Affinity;
            public uint PriorityClass, SchedulingClass;
            public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes;
            public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr CreateJobObject(IntPtr attrs, IntPtr name);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetInformationJobObject(IntPtr job, int infoClass, ref JobLimits info, uint size);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);

        private static void AttachJob()
        {
            var job = CreateJobObject(IntPtr.Zero, IntPtr.Zero);
            var limits = new JobLimits { Flags = 0x2000 };
            if (job == IntPtr.Zero ||
                !SetInformationJobObject(job, 9, ref limits, (uint)Marshal.SizeOf(typeof(JobLimits))) ||
                !AssignProcessToJobObject(job, Process.GetCurrentProcess().Handle))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            // The worker owns the only handle. Windows closes it and ends the relays on exit.
        }
    }

    internal sealed class ControlPanel : Form
    {
        private readonly TextBox sshHost = new TextBox();
        private readonly TextBox kdeDevice = new TextBox();
        private readonly TextBox serial = new TextBox();
        private readonly CheckBox fileSync = new CheckBox();
        private readonly CheckBox startup = new CheckBox();
        private readonly Label status = new Label();
        private readonly Button stop;
        private readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();

        internal ControlPanel()
        {
            Text = "DeviceShare Bridge";
            Font = new Font("Segoe UI", 10F);
            AutoScaleMode = AutoScaleMode.Dpi;
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(690, 510);
            MinimumSize = new Size(660, 535);
            BackColor = Color.FromArgb(244, 247, 251);
            ForeColor = Color.FromArgb(26, 41, 56);
            var layout = new TableLayoutPanel {
                Dock = DockStyle.Fill, AutoScroll = true, Padding = new Padding(30, 20, 30, 24),
                ColumnCount = 2
            };
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 208));
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            Controls.Add(layout);
            var title = new Label { Text = "DeviceShare Bridge", AutoSize = true, Font = new Font("Segoe UI Semibold", 23F), Margin = new Padding(0, 2, 0, 4) };
            AddWide(layout, title);
            AddWide(layout, LabelFor("Share text and files between Windows, Android, and a Linux desktop.", 16));
            var links = new FlowLayoutPanel { AutoSize = true, WrapContents = true, Margin = new Padding(0, 0, 0, 19) };
            links.Controls.Add(Link("Setup guide", Program.Guide));
            links.Controls.Add(Link("KDE Connect", "https://kdeconnect.kde.org/download.html"));
            links.Controls.Add(Link("Tailscale", "https://tailscale.com/download"));
            links.Controls.Add(Link("Syncthing", "https://syncthing.net/downloads/"));
            AddWide(layout, links);
            AddField(layout, "Linux SSH destination", sshHost);
            AddField(layout, "KDE Connect device ID", kdeDevice);
            AddField(layout, "Android serial for scrcpy", serial);
            AddWide(layout, LabelFor("All relay fields are optional. Use scrcpy on trusted local Wi-Fi.", 14));
            fileSync.Text = "Run Syncthing for the shared folder";
            startup.Text = "Start when I sign in to Windows";
            fileSync.AutoSize = startup.AutoSize = true;
            AddWide(layout, fileSync);
            AddWide(layout, startup);
            var actions = new FlowLayoutPanel { AutoSize = true, WrapContents = true, Margin = new Padding(0, 10, 0, 6) };
            var start = ButtonFor("Save and start", SaveAndStart);
            start.BackColor = Color.FromArgb(29, 77, 141);
            start.ForeColor = Color.White;
            start.FlatStyle = FlatStyle.Flat;
            stop = ButtonFor("Stop", Program.Stop);
            actions.Controls.Add(start);
            actions.Controls.Add(stop);
            actions.Controls.Add(ButtonFor("Shared folder", delegate {
                Directory.CreateDirectory(Program.Shared);
                Open(Program.Shared);
            }));
            actions.Controls.Add(ButtonFor("Sync settings", delegate { Open("http://127.0.0.1:8384"); }));
            AddWide(layout, actions);
            var footer = new FlowLayoutPanel { AutoSize = true, WrapContents = true };
            status.AutoSize = true;
            status.Margin = new Padding(0, 4, 18, 0);
            footer.Controls.Add(status);
            footer.Controls.Add(ButtonFor("Activity log", delegate {
                if (!File.Exists(Program.Log)) throw new InvalidOperationException("Start the bridge to create its log.");
                Open(Program.Log);
            }));
            AddWide(layout, footer);
            var settings = Program.Load();
            sshHost.Text = settings.SshHost;
            kdeDevice.Text = settings.KdeDevice;
            serial.Text = settings.AndroidSerial;
            fileSync.Checked = settings.FileSync;
            startup.Checked = Program.StartsAtSignIn();
            startup.CheckedChanged += delegate {
                if (!startup.Checked) Try( delegate { Program.ConfigureStartup(false); });
            };
            timer.Interval = 750;
            timer.Tick += delegate { RefreshStatus(); };
            timer.Start();
            FormClosed += delegate { timer.Dispose(); };
            RefreshStatus();
        }

        private void SaveAndStart()
        {
            Program.Save(new Settings { SshHost = sshHost.Text.Trim(), KdeDevice = kdeDevice.Text.Trim(),
                AndroidSerial = serial.Text.Trim(), FileSync = fileSync.Checked });
            Program.Stop();
            for (int i = 0; i < 20 && Program.IsRunning(); i++) Thread.Sleep(50);
            if (Program.IsRunning()) throw new InvalidOperationException("The previous bridge is still stopping. Try again in a moment.");
            Program.ConfigureStartup(startup.Checked);
            Program.Start();
            RefreshStatus();
        }

        private void RefreshStatus()
        {
            bool running = Program.IsRunning();
            status.Text = running ? "Bridge running" : "Bridge stopped";
            stop.Enabled = running;
        }

        private static void AddWide(TableLayoutPanel panel, Control control)
        {
            panel.Controls.Add(control, 0, panel.RowCount++);
            panel.SetColumnSpan(control, 2);
        }

        private static void AddField(TableLayoutPanel panel, string name, TextBox input)
        {
            int row = panel.RowCount++;
            panel.Controls.Add(LabelFor(name, 12), 0, row);
            input.Anchor = AnchorStyles.Left | AnchorStyles.Right;
            input.Margin = new Padding(0, 0, 0, 9);
            input.AccessibleName = name;
            panel.Controls.Add(input, 1, row);
        }

        private static Label LabelFor(string text, int bottom)
        {
            return new Label { Text = text, AutoSize = true, Margin = new Padding(0, 4, 8, bottom) };
        }

        private static LinkLabel Link(string text, string location)
        {
            var link = new LinkLabel { Text = text, AutoSize = true, Margin = new Padding(0, 0, 17, 0) };
            link.LinkClicked += delegate { Try(delegate { Open(location); }); };
            return link;
        }

        private static Button ButtonFor(string text, Action action)
        {
            var button = new Button { Text = text, AutoSize = true, Padding = new Padding(8, 3, 8, 3) };
            button.Click += delegate { Try(action); };
            return button;
        }

        private static void Try(Action action)
        {
            try { action(); }
            catch (Exception error) { MessageBox.Show(error.Message, "DeviceShare Bridge", MessageBoxButtons.OK, MessageBoxIcon.Information); }
        }

        private static void Open(string location)
        {
            Process.Start(new ProcessStartInfo(location) { UseShellExecute = true });
        }
    }
}
