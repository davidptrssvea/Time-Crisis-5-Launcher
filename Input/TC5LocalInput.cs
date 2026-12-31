using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using DsCore.RawInput;
using DsCore.Win32;

namespace TC5LocalCoop {
 public sealed class AudioOutput {
    public string Id {get; private set;}
    public string Label {get; private set;}

    // TC5 uses the XAudio 2.7 device list. Persist endpoint IDs, never indices.
    [ComImport, Guid("8BCF1F58-9FE7-4583-8AC6-E2ADC465C8BB"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudio27 {
        void GetDeviceCount(out uint count);
        void GetDeviceDetails(uint index, IntPtr details);
        void Initialize(uint flags, uint processor);
    }
    public static AudioOutput[] Scan() {
        var devices = new List<AudioOutput>();
        var type = Type.GetTypeFromCLSID(new Guid("5A508685-A254-4FBA-9B82-9A24B00306AF"));
        var engine = (IAudio27)Activator.CreateInstance(type);
        IntPtr data = IntPtr.Zero;
        try {
            data = Marshal.AllocHGlobal(2048);
            engine.Initialize(0, 0xFFFFFFFF);
            uint count;
            engine.GetDeviceCount(out count);
            for (uint i = 0; i < count; ++i) {
                engine.GetDeviceDetails(i, data);
                devices.Add(new AudioOutput { Id = Marshal.PtrToStringUni(data), Label = Marshal.PtrToStringUni(IntPtr.Add(data,512)) });
            }
        } finally {
            Marshal.FreeHGlobal(data);
            Marshal.ReleaseComObject(engine);
        }
        return devices.ToArray();
    }
 }
}

namespace TC5LocalCoop
{
    public sealed class Device
    {
        internal RawInputController Controller;
        public string Path { get; internal set; }
        public string Label { get; internal set; }
        public bool IsMouse { get { return Controller != null && Controller.DeviceType == RawInputDeviceType.RIM_TYPEMOUSE; } }
        public bool IsXInputMirror
        {
            get { return Controller != null && Path.IndexOf("&IG_", StringComparison.OrdinalIgnoreCase) >= 0; }
        }

        public static Device[] Scan()
        {
            var types = new[] { RawInputDeviceType.RIM_TYPEMOUSE, RawInputDeviceType.RIM_TYPEHID };
            var controllers = RawInputHelper.GetRawInputDevices(types).Where(controller =>
                controller.DeviceHandle != IntPtr.Zero && !String.IsNullOrEmpty(controller.DeviceName) &&
                (controller.DeviceType == RawInputDeviceType.RIM_TYPEMOUSE ||
                    ((controller.DHidUsage == HidUsage.Joystick || controller.DHidUsage == HidUsage.Gamepad) &&
                        controller.AxisList.Contains(0x30) && controller.AxisList.Contains(0x31))));
            var devices = new List<Device>();
            foreach (var controller in controllers.OrderBy(c => c.DeviceName, StringComparer.OrdinalIgnoreCase))
            {
                string path = controller.DeviceName;
                bool mouse = controller.DeviceType == RawInputDeviceType.RIM_TYPEMOUSE;

                // These composite receivers also expose HID collections that do not
                // represent a separate aiming device.
                bool logitechReceiver = path.IndexOf("VID_046D&PID_C548&", StringComparison.OrdinalIgnoreCase) >= 0;
                if ((logitechReceiver && !mouse && path.IndexOf("&MI_03#", StringComparison.OrdinalIgnoreCase) >= 0) ||
                    path.IndexOf("VID_413C&PID_2126&MI_02&Col03#", StringComparison.OrdinalIgnoreCase) >= 0)
                    continue;

                string label;
                if (logitechReceiver && mouse)
                    label = "Logitech USB Receiver (mouse)";
                else if (mouse && path.IndexOf("VID_16C0&PID_0F38&MI_02&Col02#", StringComparison.OrdinalIgnoreCase) >= 0)
                    label = "Sinden Lightgun";
                else
                {
                    string product = controller.ProductName;
                    if (String.IsNullOrWhiteSpace(product) || product.Equals("[Unknown Product]", StringComparison.OrdinalIgnoreCase))
                        product = String.IsNullOrEmpty(controller.VID) ? "Raw input device" : controller.VID + ":" + controller.PID;
                    label = product + (mouse ? " (mouse)" : " (HID controller)");
                }
                devices.Add(new Device { Controller = controller, Path = path, Label = label });
            }

            // Keep genuinely separate devices with identical product names selectable.
            foreach (var group in devices.GroupBy(device => device.Label, StringComparer.OrdinalIgnoreCase).Where(group => group.Count() > 1))
            {
                int number = 1;
                foreach (var device in group)
                    device.Label = group.Key + " #" + number++;
            }
            for (int slot = 0; slot < Gamepad.Slots; slot++)
            {
                Gamepad.State state;
                if (Gamepad.Read(slot, out state))
                    devices.Add(new Device { Path = Gamepad.Path(slot), Label = "Gamepad " + (slot + 1) + " (XInput)" });
            }
            for (int i = 1; i <= 2; i++)
                devices.Add(new Device { Path = "Keyboard:" + i, Label = "Shared keyboard " + i });
            return devices.ToArray();
        }
    }

    // A composite gun may report aim and trigger on different Raw Input interfaces.
    // Bind only the chosen button, never use the foreground window to select a player.
    internal static class Trigger
    {
        [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
        private static extern uint GetRawInputDeviceInfoW(IntPtr device, uint command,
            System.Text.StringBuilder buffer, ref uint length);

        internal static string Path(IntPtr device)
        {
            if (device == IntPtr.Zero) return null;
            uint size = 1024;
            var buffer = new System.Text.StringBuilder((int)size);
            uint read = GetRawInputDeviceInfoW(device, 0x20000007, buffer, ref size);
            return read == 0 || read == UInt32.MaxValue ? null : buffer.ToString();
        }

        internal static string Token(string path, int key)
        {
            return String.IsNullOrEmpty(path) ? null : key.ToString(CultureInfo.InvariantCulture) + ":" + path;
        }

        internal static readonly int[] MouseKeys = { 1, 2, 4, 5, 6 };
    }

    public sealed class DevicePicker : NativeWindow, IDisposable
    {
        private readonly Device[] devices = Device.Scan();
        private readonly PadButton[] lastButtons = new PadButton[Gamepad.Slots];
        private readonly bool hasXInput;
        public string Selection { get; private set; }

        public bool TriggerOnly { get; private set; }

        public DevicePicker() : this(false) { }
        public DevicePicker(bool triggerOnly)
        {
            hasXInput = devices.Any(device => Gamepad.Slot(device.Path) >= 0);
            CreateHandle(new CreateParams { Caption = "Time Crisis 5 Identify Device", Parent = new IntPtr(-3) });
            for (int slot = 0; slot < lastButtons.Length; slot++) lastButtons[slot] = Gamepad.ReadButtons(slot);
            TriggerOnly = triggerOnly;
            try { Native.RegisterRawInput(Handle, triggerOnly); }
            catch { DestroyHandle(); throw; }
        }

        protected override void WndProc(ref Message message)
        {
            RawInputHeader header;
            if (message.Msg == 0xFF && Selection == null && Native.ReadHeader(message.LParam, out header))
            {
                if (TriggerOnly)
                {
                    if (header.dwType == RawInputDeviceType.RIM_TYPEMOUSE)
                    {
                        RawInputDataMouse mouse;
                        if (Native.ReadMouse(message.LParam, out mouse))
                            for (int i = 0; i < Trigger.MouseKeys.Length; ++i)
                                if (((int)mouse.data.usButtonFlags & (1 << (i * 2))) != 0)
                                    Selection = Trigger.Token(Trigger.Path(header.hDevice), Trigger.MouseKeys[i]);
                    }
                    else if (header.dwType == RawInputDeviceType.RIM_TYPEKEYBOARD)
                    {
                        Native.KeyboardPacket packet;
                        uint size = (uint)Marshal.SizeOf(typeof(Native.KeyboardPacket));
                        if (Native.GetRawInputData(message.LParam, RawInputUiCommand.RID_INPUT, out packet, ref size, Native.HeaderSize) != UInt32.MaxValue &&
                            (packet.Flags & 1) == 0 && packet.Key > 6 && packet.Key < 255 && packet.Key != 27 &&
                            packet.Key != 16 && packet.Key != 17 && packet.Key != 18)
                            Selection = Trigger.Token(Trigger.Path(header.hDevice), packet.Key);
                    }
                    base.WndProc(ref message);
                    return;
                }
                Device device = Array.Find(devices, item => item.Controller != null &&
                    (!hasXInput || !item.IsXInputMirror) && item.Controller.DeviceHandle == header.hDevice);
                if (device != null)
                {
                    bool pressed;
                    if (header.dwType == RawInputDeviceType.RIM_TYPEMOUSE)
                    {
                        RawInputDataMouse packet;
                        pressed = Native.ReadMouse(message.LParam, out packet) && ((int)packet.data.usButtonFlags & 0x155) != 0;
                    }
                    else
                    {
                        device.Controller.ProcessRawInputData(message.LParam);
                        pressed = device.Controller.Hid_Buttons != null && device.Controller.Hid_Buttons.Any(button => button);
                    }
                    if (pressed) Selection = device.Path;
                }
            }
            base.WndProc(ref message);
        }

        public string ReadSelection()
        {
            if (TriggerOnly) return Selection;
            for (int slot = 0; Selection == null && slot < lastButtons.Length; slot++)
            {
                PadButton current = Gamepad.ReadButtons(slot);
                if ((current & ~lastButtons[slot]) != PadButton.None) Selection = Gamepad.Path(slot);
                lastButtons[slot] = current;
            }
            return Selection;
        }

        public void Dispose() { DestroyHandle(); }
    }

    public sealed class CabinetDisplay
    {
        internal string SourceName;
        public string Id { get; internal set; }
        public string Label { get; private set; }
        public Rectangle Bounds { get; private set; }

        internal CabinetDisplay(Screen screen)
        {
            // Use the monitor interface path so Windows can renumber the displays.
            var device = new Native.DisplayDevice { Size = Marshal.SizeOf(typeof(Native.DisplayDevice)) };
            SourceName = screen.DeviceName;
            Id = Native.EnumDisplayDevices(screen.DeviceName, 0, ref device, 1) && !String.IsNullOrEmpty(device.Id)
                ? device.Id : screen.DeviceName;
            Bounds = screen.Bounds;
            string number = screen.DeviceName.Replace(@"\\.\DISPLAY", "");
            Label = String.Format("Display {0}   {1} x {2}{3}", number, Bounds.Width, Bounds.Height,
                screen.Primary ? "   (primary)" : "");
        }
    }

    public static class Desktop
    {
        public static bool CabinetsReady(IntPtr first, IntPtr second)
        {
            return IsCabinetReady(first) && IsCabinetReady(second);
        }

        public static bool IsCabinetReady(IntPtr window)
        {
            return Native.GetProp(window, "TimeCrisis5.LocalCoop.Ready.v1") != IntPtr.Zero;
        }

        public static CabinetDisplay[] GetDisplays()
        {
            IntPtr previous = Native.SetThreadDpiAwarenessContext(new IntPtr(-4));
            try
            {
                var displays = Screen.AllScreens.OrderByDescending(screen => screen.Primary)
                    .ThenBy(screen => screen.DeviceName).Select(screen => new CabinetDisplay(screen)).ToArray();
                ResolveDuplicateIds(displays);
                return displays;
            }
            finally { if (previous != IntPtr.Zero) Native.SetThreadDpiAwarenessContext(previous); }
        }

        internal static void ResolveDuplicateIds(CabinetDisplay[] displays)
        {
            // Some display drivers return one monitor path for two extended outputs.
            foreach (var group in displays.GroupBy(d => d.Id, StringComparer.OrdinalIgnoreCase))
                if (group.Count() > 1)
                    foreach (var display in group) display.Id = display.SourceName;
        }

        public static Rectangle[] GetFullscreenBounds(string first, string second)
        {
            var displays = GetDisplays();
            if (displays.Length < 2)
                throw new InvalidOperationException("Set Windows to Extend these displays, or select Side by side in Game & System.");
            if (String.Equals(first, second, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Choose a different display for each player.");
            var bounds = new Rectangle[2];
            string[] ids = { first, second };
            for (int index = 0; index < ids.Length; index++)
            {
                var display = displays.FirstOrDefault(item => String.Equals(item.Id, ids[index], StringComparison.OrdinalIgnoreCase));
                if (display == null)
                    throw new InvalidOperationException("Select a connected display for Player " + (index + 1) + " in Game & System.");
                bounds[index] = display.Bounds;
            }
            return bounds;
        }

        public static Rectangle[] GetCabinetBounds()
        {
            return GetCabinetBounds(false);
        }

        public static Rectangle[] GetCabinetBounds(bool fullscreenFit)
        {
            return GetCabinetBounds(fullscreenFit, false);
        }

        public static Rectangle[] GetCabinetBounds(bool fullscreenFit, bool bezel)
        {
            IntPtr previous = Native.SetThreadDpiAwarenessContext(new IntPtr(-4));
            try
            {
                Rectangle workArea = fullscreenFit ? Screen.PrimaryScreen.Bounds : Screen.PrimaryScreen.WorkingArea;
                return FitViews(workArea, fullscreenFit && bezel);
            }
            finally { if (previous != IntPtr.Zero) Native.SetThreadDpiAwarenessContext(previous); }
        }

        public static Rectangle[] FitViews(Rectangle workArea, bool bezel)
        {
            int pad = bezel ? Math.Max(4, Math.Min(32, workArea.Width / 96)) : 0;
            int width = Math.Min(1920, Math.Min(workArea.Width / 2 - 2 * pad, (workArea.Height - 2 * pad) * 16 / 9));
            width -= width % 16;
            if (width < 320 && bezel) return FitViews(workArea, false);
            if (width < 320) throw new InvalidOperationException("Local co-op needs a desktop at least 640 pixels wide.");
            int height = width * 9 / 16;
            int center = workArea.Left + workArea.Width / 2;
            int top = workArea.Top + (workArea.Height - height) / 2;
            return new[] { new Rectangle(center - width - pad, top, width, height),
                new Rectangle(center + pad, top, width, height) };
        }

        // Keep both UE3 back buffers at the Fit resolution. D3D9 scales each
        // presentation to the client rectangle used for the player's aim.
        public static Rectangle[] GetFillBounds(Rectangle screen)
        {
            int half = screen.Width / 2;
            if (half < 320 || screen.Height < 1)
                throw new InvalidOperationException("Local co-op needs a desktop at least 640 pixels wide.");
            return new[] {
                new Rectangle(screen.Left, screen.Top, half, screen.Height),
                new Rectangle(screen.Left + half, screen.Top, screen.Width - half, screen.Height)
            };
        }

        public static void StretchToDesktop(IntPtr window)
        {
            IntPtr previous = Native.SetThreadDpiAwarenessContext(new IntPtr(-4));
            try { PlaceCabinet(window, Screen.PrimaryScreen.Bounds); }
            finally { if (previous != IntPtr.Zero) Native.SetThreadDpiAwarenessContext(previous); }
        }

        internal static void PlaceCabinet(IntPtr window, Rectangle bounds)
        {
            IntPtr previous = Native.SetThreadDpiAwarenessContext(new IntPtr(-4));
            try
            {
                int style = Native.GetWindowLong(window, -16);
                Native.SetWindowLong(window, -16, style & ~0x00CF0000);
                if (!Native.SetWindowPos(window, IntPtr.Zero, bounds.X, bounds.Y, bounds.Width, bounds.Height, 0x4034))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
            }
            finally { if (previous != IntPtr.Zero) Native.SetThreadDpiAwarenessContext(previous); }
        }
    }

    // One non-activating backdrop in the input process. Keep both game windows
    // outside its region so a focus change can never obscure either player.
    internal sealed class CabinetBackground : Form
    {
        private readonly Bitmap artwork;
        private readonly Rectangle[] frames;

        internal CabinetBackground(Rectangle screen, Rectangle[] views, string path, bool bezel)
        {
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            AutoScaleMode = AutoScaleMode.None;
            ShowInTaskbar = false;
            TopMost = true;
            BackColor = Color.Black;
            Bounds = screen;
            var bars = new Region(ClientRectangle);
            foreach (Rectangle view in views)
            {
                Rectangle hole = view;
                hole.Offset(-screen.X, -screen.Y);
                bars.Exclude(hole);
            }
            Region = bars;
            if (bezel && views[1].Left > views[0].Right) {
                frames = (Rectangle[])views.Clone();
                for (int i = 0; i < frames.Length; i++) frames[i].Offset(-screen.X, -screen.Y);
            }
            artwork = LoadArtwork(path, screen.Size);
        }

        protected override bool ShowWithoutActivation { get { return true; } }
        protected override CreateParams CreateParams
        {
            get
            {
                var cp = base.CreateParams;
                cp.ExStyle |= 0x08000080; // WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW
                return cp;
            }
        }

        private static Bitmap LoadArtwork(string path, Size size)
        {
            if (String.IsNullOrEmpty(path) || path.Length < 4 || path[1] != ':' ||
                (path[2] != '\\' && path[2] != '/')) return null;
            Bitmap result = null;
            try
            {
                using (var file = File.OpenRead(path))
                {
                    if (file.Length > 64L * 1024 * 1024) return null;
                    using (var image = Image.FromStream(file, false, false))
                    {
                        var format = image.RawFormat.Guid;
                        if (format != System.Drawing.Imaging.ImageFormat.Png.Guid &&
                            format != System.Drawing.Imaging.ImageFormat.Jpeg.Guid &&
                            format != System.Drawing.Imaging.ImageFormat.Bmp.Guid) return null;
                        if (image.Width > 16384 || image.Height > 16384 ||
                            (long)image.Width * image.Height > 67108864) return null;
                        // Crop the source centrally to cover the monitor. Decode and
                        // scale only once, then release the original file immediately.
                        double scale = Math.Max((double)size.Width / image.Width, (double)size.Height / image.Height);
                        float width = (float)(size.Width / scale), height = (float)(size.Height / scale);
                        result = new Bitmap(size.Width, size.Height);
                        using (var g = Graphics.FromImage(result))
                        {
                            g.Clear(Color.Black);
                            g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
                            using (var attributes = new System.Drawing.Imaging.ImageAttributes())
                            {
                                attributes.SetWrapMode(System.Drawing.Drawing2D.WrapMode.TileFlipXY);
                                g.DrawImage(image, new Rectangle(Point.Empty, size),
                                    (image.Width - width) / 2, (image.Height - height) / 2,
                                    width, height, GraphicsUnit.Pixel, attributes);
                            }
                        }
                    }
                }
                return result;
            }
            catch (Exception ex)
            {
                // Invalid image data can also raise OutOfMemoryException in GDI+.
                if (result != null) result.Dispose();
                if (!(ex is IOException || ex is UnauthorizedAccessException || ex is ArgumentException ||
                      ex is OutOfMemoryException || ex is ExternalException || ex is NotSupportedException)) throw;
                return null;
            }
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            if (artwork == null) base.OnPaintBackground(e);
            else e.Graphics.DrawImageUnscaled(artwork, 0, 0);
            if (frames == null) return;
            int stroke = Math.Max(2, ClientSize.Width / 600);
            for (int i = 0; i < frames.Length; i++) {
                Rectangle rect = Rectangle.Inflate(frames[i], stroke, stroke);
                Color color = i == 0 ? Color.FromArgb(238, 66, 54) : Color.FromArgb(54, 166, 242);
                using (var edge = new Pen(color, stroke))
                    e.Graphics.DrawRectangle(edge, rect);
            }
            int center = (frames[0].Right + frames[1].Left) / 2;
            using (var divider = new Pen(Color.FromArgb(85, 90, 101), stroke))
                e.Graphics.DrawLine(divider, center, frames[0].Top, center, frames[0].Bottom);
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing && artwork != null) artwork.Dispose();
            base.Dispose(disposing);
        }
    }

    public sealed class PlayerProfile
    {
        public string LeftPedalToken { get; set; }
        public string RightPedalToken { get; set; }
        public string TriggerToken { get; set; }
        public string DevicePath { get; set; }
        public int Sensitivity { get; set; }
        public string[] AimKeys { get; set; }
        public bool AbsoluteToWindow { get; set; }
        public string DisplayId { get; set; }
        public Dictionary<string, string> Bindings { get; set; }
        public Dictionary<string, string> GamepadBindings { get; set; }
        public string GamepadStick { get; set; }
        public string SightMode { get; set; }
        public string SightStyle { get; set; }
        public string SightSize { get; set; }
    }

    internal static class Native
    {
        internal static readonly uint HeaderSize = (uint)Marshal.SizeOf(typeof(RawInputHeader));

        [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)] internal static extern uint RegisterWindowMessage(string name);
        [DllImport("user32.dll", SetLastError = true)] internal static extern bool PostMessage(IntPtr window, uint message, UIntPtr operation, IntPtr data);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] internal static extern IntPtr GetProp(IntPtr window, string name);
        [DllImport("user32.dll")] internal static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] internal static extern bool IsIconic(IntPtr window);
        [DllImport("user32.dll")] internal static extern bool IsWindow(IntPtr window);
        [DllImport("user32.dll")] internal static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        internal static extern bool EnumDisplayDevices(string name, int index, ref DisplayDevice device, uint flags);

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        internal struct DisplayDevice
        {
            internal int Size;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] internal string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] internal string Description;
            internal uint Flags;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] internal string Id;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] internal string Key;
        }
        [DllImport("user32.dll")] internal static extern int GetWindowLong(IntPtr window, int index);
        [DllImport("user32.dll")] internal static extern int SetWindowLong(IntPtr window, int index, int value);
        [DllImport("user32.dll", SetLastError = true)] internal static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
        [DllImport("user32.dll")] internal static extern bool ClipCursor(IntPtr rectangle);
        [DllImport("user32.dll")] internal static extern bool ClipCursor(ref Rect rectangle);
        [DllImport("user32.dll")] internal static extern bool GetClipCursor(out Rect rectangle);
        [DllImport("user32.dll")] internal static extern bool GetClientRect(IntPtr window, out Rect rectangle);
        [DllImport("user32.dll")] internal static extern bool ClientToScreen(IntPtr window, ref Point point);
        [DllImport("user32.dll")] internal static extern uint GetRawInputData(IntPtr handle, RawInputUiCommand command,
            out KeyboardPacket packet, ref uint packetSize, uint headerSize);

        [StructLayout(LayoutKind.Sequential)] internal struct Rect
        {
            internal int Left, Top, Right, Bottom;
        }

        [StructLayout(LayoutKind.Sequential)] internal struct KeyboardPacket
        {
            internal RawInputHeader Header;
            internal ushort MakeCode, Flags, Reserved, Key;
            internal uint Message, ExtraInformation;
        }

        internal static Rectangle ClientBounds(IntPtr window)
        {
            Rect client;
            var origin = new Point();
            if (!GetClientRect(window, out client) || !ClientToScreen(window, ref origin)) return Rectangle.Empty;
            return new Rectangle(origin.X, origin.Y, client.Right, client.Bottom);
        }

        internal static void RegisterRawInput(IntPtr window, bool trackKeyboard)
        {
            var usages = new List<HidUsage> { HidUsage.Mouse, HidUsage.Joystick, HidUsage.Gamepad };
            if (trackKeyboard) usages.Add(HidUsage.Keyboard);
            var devices = usages.Select(usage => new RawInputDevice {
                UsagePage = HidUsagePage.GENERIC, Usage = usage, hwndTarget = window,
                dwFlags = (RawInputDeviceFlags)(trackKeyboard ? 0x2100 : 0x0100) }).ToArray();
            if (!Win32API.RegisterRawInputDevices(devices, (uint)devices.Length, (uint)Marshal.SizeOf(devices[0])))
                throw new Win32Exception(Marshal.GetLastWin32Error(), "Could not register the co-op input devices.");
        }

        internal static bool ReadHeader(IntPtr handle, out RawInputHeader header)
        {
            uint size = HeaderSize;
            return Win32API.GetRawInputData(handle, RawInputUiCommand.RID_HEADER, out header, ref size, HeaderSize) != UInt32.MaxValue;
        }

        internal static bool ReadMouse(IntPtr handle, out RawInputDataMouse packet)
        {
            uint size = (uint)Marshal.SizeOf(typeof(RawInputDataMouse));
            return Win32API.GetRawInputData(handle, RawInputUiCommand.RID_INPUT, out packet, ref size, HeaderSize) != UInt32.MaxValue;
        }
    }

    internal sealed class Cabinet
    {
        internal static readonly string[] Actions = { "Fire", "LeftPedal", "RightPedal", "Weapon", "Credit", "Crosshair", "Quit", "Start", "Skip" };
        private const int ToggleSight = 5;
        private const double PadSightHoldSeconds = 0.65;
        internal readonly IntPtr Window;
        internal readonly PlayerProfile Profile;
        internal readonly int PadSlot;
        internal readonly bool UsesVectorSight;
        internal Device Device;
        internal Rectangle Bounds;
        private readonly uint message;
        private readonly Dictionary<int, int> bindings = new Dictionary<int, int>();
        private readonly Dictionary<int, int> downKeys = new Dictionary<int, int>();
        private readonly PadButton[] padBindings = new PadButton[Actions.Length];
        private readonly bool[] padDown = new bool[Actions.Length];
        private double padSightHold;
        private int lastPadProbe;
        private bool padDisconnected;
        private double x = 0.5, y = 0.5;
        private IntPtr lastAim = new IntPtr(-1);
        private IntPtr pendingAim;
        private bool aimChanged;
        internal int AbsolutePackets, CornerPackets, TriggerPresses, CreditPresses, StartPresses;
        internal bool IsSinden { get { return Profile.DevicePath != null &&
            Profile.DevicePath.IndexOf("VID_16C0&PID_0F38", StringComparison.OrdinalIgnoreCase) >= 0; } }
        internal bool SightVisible = true;

        internal Point SightPosition
        {
            get
            {
                return new Point(Bounds.Left + (int)Math.Round(x * (Bounds.Width - 1)),
                    Bounds.Top + (int)Math.Round(y * (Bounds.Height - 1)));
            }
        }

        internal Cabinet(IntPtr window, PlayerProfile profile, uint inputMessage)
        {
            Window = window;
            Profile = profile;
            PadSlot = Gamepad.Slot(profile.DevicePath);
            if (profile.DevicePath != null && profile.DevicePath.StartsWith("Keyboard:"))
                aimKeys = profile.AimKeys.Select(ParseBinding).ToArray();
            UsesVectorSight = String.IsNullOrEmpty(profile.SightMode) || profile.SightMode == "HD4K";
            message = inputMessage;
            for (int action = 0; action < Actions.Length; action++)
            {
                if (action > 2 || String.IsNullOrEmpty(PairToken(action)))
                    bindings.Add(ParseBinding(profile.Bindings[Actions[action]]), action);
                if (PadSlot >= 0 && Actions[action] != "Start" && Actions[action] != "Skip")
                    padBindings[action] = (PadButton)Enum.Parse(typeof(PadButton), profile.GamepadBindings[Actions[action]]);
            }
        }

        internal static int ParseBinding(string value)
        {
            string[] parts = value.Split('+');
            string key = parts[parts.Length - 1];
            string[] digits = { "Zero", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine" };
            bool numPad = key.StartsWith("NumPad", StringComparison.Ordinal);
            int digit = Array.IndexOf(digits, numPad ? key.Substring(6) : key);
            if (digit >= 0) key = (numPad ? "NumPad" : "D") + digit;
            switch (key)
            {
                case "LeftMouseButton": key = "LButton"; break;
                case "RightMouseButton": key = "RButton"; break;
                case "MiddleMouseButton": key = "MButton"; break;
                case "ThumbMouseButton": key = "XButton1"; break;
                case "ThumbMouseButton2": key = "XButton2"; break;
                case "SpaceBar": key = "Space"; break;
                case "BackSpace": key = "Back"; break;
            }
            Keys virtualKey;
            if (!Enum.TryParse(key, true, out virtualKey)) throw new ArgumentException("Unsupported binding " + value);
            int modifiers = (parts.Contains("Shift") ? 1 : 0) | (parts.Contains("Ctrl") ? 2 : 0) | (parts.Contains("Alt") ? 4 : 0);
            return (int)virtualKey | (modifiers << 8);
        }

        internal void Send(uint operation, IntPtr data)
        {
            Native.PostMessage(Window, message, new UIntPtr(operation), data);
        }

        private readonly int[] aimKeys;
        private readonly bool[] aiming = new bool[4];

        internal void PollKeyboard(double seconds)
        {
            if (aimKeys == null) return;
            int dx = (aiming[3] ? 1 : 0) - (aiming[1] ? 1 : 0);
            int dy = (aiming[2] ? 1 : 0) - (aiming[0] ? 1 : 0);
            if (dx == 0 && dy == 0) return;
            double step = seconds * Profile.Sensitivity / 100.0;
            x = Clamp(x + dx * step);
            y = Clamp(y + dy * step);
            UpdateAim();
        }

        internal void Key(int key, int modifiers, bool down)
        {
            int action;
            if (!down)
            {
                if (aimKeys != null) {
                    int index = Array.IndexOf(aimKeys, key);
                    if (index >= 0) aiming[index] = false;
                }
                if (!downKeys.TryGetValue(key, out action)) return;
                downKeys.Remove(key);
                if (!padDown[action]) SetAction(action, false);
                return;
            }
            if (aimKeys != null && modifiers == 0) {
                int index = Array.IndexOf(aimKeys, key);
                if (index >= 0) { aiming[index] = true; return; }
            }
            if (downKeys.ContainsKey(key) || !bindings.TryGetValue(key | (modifiers << 8), out action)) return;
            FlushAim();
            downKeys.Add(key, action);
            if (!padDown[action]) SetAction(action, true);
        }

        internal string PairToken(int action)
        {
            return action == 0 ? Profile.TriggerToken : action == 1 ? Profile.LeftPedalToken : Profile.RightPedalToken;
        }
        private readonly bool[] paired = new bool[3];
        internal void PairButton(int action, bool down)
        {
            if (paired[action] == down) return;
            paired[action] = down;
            if (down) FlushAim();
            if (!padDown[action]) SetAction(action, down);
        }
        internal void Fire(bool down)
        {
            PairButton(0, down);
        }

        internal void ReleaseAll()
        {
            foreach (int action in downKeys.Values)
                if (!padDown[action]) SetAction(action, false);
            Array.Clear(aiming, 0, aiming.Length);
            downKeys.Clear();
            for (int i = 0; i < paired.Length; i++) PairButton(i, false);
            SetPadButtons(PadButton.None);
        }

        private void SetAction(int action, bool down)
        {
            if (action == 0 && down) ++TriggerPresses;
            if (action == 4 && down) ++CreditPresses;
            if (action == 7 && down) ++StartPresses;
            if (action == ToggleSight && Profile.SightMode == "Off") return;
            if (action == ToggleSight && UsesVectorSight)
            {
                if (down) SightVisible = !SightVisible;
            }
            else Send((down ? 0x100u : 0x200u) + (uint)action, IntPtr.Zero);
        }

        private void SetPadButtons(PadButton buttons, double seconds = 0)
        {
            for (int action = 0; action < Actions.Length; action++)
            {
                bool down = (buttons & padBindings[action]) != PadButton.None;
                if (action == ToggleSight && UsesVectorSight)
                {
                    // A brief press while navigating must not leave the player without a sight.
                    double held = down ? padSightHold + seconds : 0;
                    if (padSightHold < PadSightHoldSeconds && held >= PadSightHoldSeconds && !downKeys.ContainsValue(action))
                        SetAction(action, true);
                    padSightHold = held;
                    padDown[action] = down;
                    continue;
                }
                if (padDown[action] == down) continue;
                padDown[action] = down;
                if (!downKeys.ContainsValue(action) && (action >= paired.Length || !paired[action])) SetAction(action, down);
            }
        }

        internal void PollGamepad(int now, double seconds)
        {
            if (PadSlot < 0 || (padDisconnected && unchecked(now - lastPadProbe) < 500)) return;
            lastPadProbe = now;
            Gamepad.State state;
            padDisconnected = !Gamepad.Read(PadSlot, out state);
            if (padDisconnected)
            {
                SetPadButtons(PadButton.None);
                return;
            }
            ApplyGamepadSample(state, seconds);
        }

        internal void ApplyGamepadSample(Gamepad.State state, double seconds)
        {
            double horizontal, vertical;
            state.Aim(Profile.GamepadStick, out horizontal, out vertical);
            if ((horizontal != 0 || vertical != 0) && Bounds.Width > 1 && Bounds.Height > 1)
            {
                if (!padDown[ToggleSight]) SightVisible = true;
                double travel = seconds * 0.9 * Profile.Sensitivity / 100.0;
                x = Clamp(x + horizontal * travel);
                y = Clamp(y + vertical * travel * (Bounds.Width - 1) / (Bounds.Height - 1));
                UpdateAim();
                FlushAim();
            }
            SetPadButtons(state.Buttons, seconds);
        }

        private static double Clamp(double value) { return Math.Min(1.0, Math.Max(0.0, value)); }

        internal void PointAt(int px, int py, Rectangle inputArea, bool relative)
        {
            Rectangle bounds = Bounds;
            if (bounds.Width < 2 || bounds.Height < 2) return;
            if (relative)
            {
                double gain = Profile.Sensitivity / 100.0;
                x = Clamp(x + px * gain / (bounds.Width - 1));
                y = Clamp(y + py * gain / (bounds.Height - 1));
            }
            else if (Profile.AbsoluteToWindow)
            {
                x = Clamp(px / 65535.0);
                y = Clamp(py / 65535.0);
            }
            else
            {
                x = Clamp((inputArea.Left + px / 65535.0 * (inputArea.Width - 1) - bounds.Left) / (bounds.Width - 1));
                y = Clamp((inputArea.Top + py / 65535.0 * (inputArea.Height - 1) - bounds.Top) / (bounds.Height - 1));
            }
            UpdateAim();
        }

        private void UpdateAim()
        {
            pendingAim = new IntPtr((long)Math.Round(x * 65535) | ((long)Math.Round(y * 65535) << 16));
            aimChanged = true;
        }

        internal void FlushAim()
        {
            if (!aimChanged) return;
            aimChanged = false;
            if (pendingAim == lastAim) return;
            lastAim = pendingAim;
            Send(2, lastAim);
        }
    }

    internal sealed class Router : NativeWindow, IDisposable
    {
        private static readonly int[] MouseKeys = Trigger.MouseKeys;
        private readonly Dictionary<IntPtr, string> paths = new Dictionary<IntPtr, string>();
        private bool RouteTrigger(IntPtr device, int key, bool down)
        {
            if (cabinets.Length != 2) return false;
            bool assigned = false;
            foreach (var cabinet in cabinets)
                for (int i = 0; i < 3; i++)
                    if (!String.IsNullOrEmpty(cabinet.PairToken(i))) assigned = true;
            if (!assigned) return false;
            string path;
            if (!paths.TryGetValue(device, out path)) paths[device] = path = Trigger.Path(device);
            string token = Trigger.Token(path, key);
            if (token == null) return false;
            foreach (var cabinet in cabinets)
                for (int action = 0; action < 3; action++)
                if (String.Equals(cabinet.PairToken(action), token, StringComparison.OrdinalIgnoreCase))
                {
                    cabinet.PairButton(action, down);
                    return true;
                }
            return false;
        }
        private readonly Cabinet[] cabinets;
        private readonly Timer timer = new Timer { Interval = 8 };
        private readonly HashSet<int> heldModifiers = new HashSet<int>();
        private Native.Rect previousClip;
        private IntPtr clippedWindow;
        private Rectangle clippedBounds;
        private IntPtr routedForeground;
        private bool routing;
        private int lastAttach;
        private long lastPoll;
        private readonly Rectangle[] layout;
        private readonly CabinetBackground background;
        private readonly TC5Crosshair.Program.CrosshairForm[] sights;
        private Rectangle desktop, primary;

        internal Router(IntPtr[] windows, PlayerProfile[] profiles)
        {
            uint message = Native.RegisterWindowMessage("TimeCrisis5.LocalCoop.Input.v1");
            if (message == 0) throw new Win32Exception(Marshal.GetLastWin32Error());
            if (windows.Length == 2)
            {
                bool separate = profiles.Any(profile => !String.IsNullOrEmpty(profile.DisplayId));
                bool fill = !separate && Environment.GetEnvironmentVariable("TC5_SPLIT_FILL") == "1";
                bool fit = !separate && !fill && Environment.GetEnvironmentVariable("TC5_SPLIT_FIT") == "1";
                bool bezel = fit && Environment.GetEnvironmentVariable("TC5_BEZEL") == "1";
                layout = separate
                    ? Desktop.GetFullscreenBounds(profiles[0].DisplayId, profiles[1].DisplayId)
                    : fill ? Desktop.GetFillBounds(Screen.PrimaryScreen.Bounds) : Desktop.GetCabinetBounds(fit, bezel);
                if (!separate && !fill)
                    background = new CabinetBackground(Screen.PrimaryScreen.Bounds, layout,
                        Environment.GetEnvironmentVariable("TC5_SPLIT_BACKGROUND"), bezel);
            }
            cabinets = profiles.Select((profile, index) => new Cabinet(windows[index], profile, message)).ToArray();
            RefreshDevices(true);
            CreateHandle(new CreateParams { Caption = "Time Crisis 5 Local Input", Parent = new IntPtr(-3) });
            Native.RegisterRawInput(Handle, true);
            sights = profiles.Select((profile, index) => new TC5Crosshair.Program.CrosshairForm(null, IntPtr.Zero,
                profile.SightStyle ?? (index == 0 ? "TacticalRed" : "ArcadeCyan"), profile.SightSize)).ToArray();
            timer.Tick += delegate { UpdateStatus(); };
            foreach (var cabinet in cabinets) cabinet.Send(1, IntPtr.Zero);
            timer.Start();
        }

        internal void SaveDiagnostics(string errorFile)
        {
            try {
                string log = System.IO.Path.Combine(System.IO.Path.GetDirectoryName(errorFile), "latest-routing.log");
                File.WriteAllLines(log, cabinets.Select((c,i) => String.Format(CultureInfo.InvariantCulture,
                    "P{0} client={1}x{2} absolute={3} cornerSamplesIgnored={4} triggerPresses={5} creditPresses={6} startPresses={7}",
                    i+1, c.Bounds.Width, c.Bounds.Height, c.AbsolutePackets, c.CornerPackets, c.TriggerPresses, c.CreditPresses, c.StartPresses)));
            } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }

        private void RefreshDevices(bool requireBoth)
        {
            paths.Clear();
            Device[] current = Device.Scan();
            foreach (var cabinet in cabinets)
            {
                Device next = current.FirstOrDefault(device => String.Equals(device.Path, cabinet.Profile.DevicePath, StringComparison.OrdinalIgnoreCase));
                if (requireBoth && next == null) throw new InvalidOperationException("A selected aim device is disconnected.");
                if (next == null && cabinet.Device != null) cabinet.ReleaseAll();
                cabinet.Device = next;
            }
        }

        private void Unclip()
        {
            if (clippedWindow == IntPtr.Zero) return;
            Native.ClipCursor(ref previousClip);
            clippedWindow = IntPtr.Zero;
        }

        private void SetCabinetOrder(bool active)
        {
            // Raise the pair together during play, then return both windows to
            // the normal desktop stack as soon as the player switches apps.
            if (background != null) background.Visible = active;
            var order = new IntPtr(active ? -1 : -2);
            foreach (var cabinet in cabinets)
                if (Native.IsWindow(cabinet.Window)) Native.SetWindowPos(cabinet.Window, order, 0, 0, 0, 0, 0x4013);
        }

        private bool UpdateStatus()
        {
            if (cabinets.Any(cabinet => !Native.IsWindow(cabinet.Window)))
            {
                Application.ExitThread();
                return false;
            }
            int now = Environment.TickCount;
            if (unchecked(now - lastAttach) >= 250)
            {
                for (int index = 0; index < cabinets.Length; index++)
                {
                    Cabinet cabinet = cabinets[index];
                    if (!Desktop.IsCabinetReady(cabinet.Window)) cabinet.Send(1, IntPtr.Zero);
                    else if (layout != null && !Native.IsIconic(cabinet.Window) && Native.ClientBounds(cabinet.Window) != layout[index])
                        Desktop.PlaceCabinet(cabinet.Window, layout[index]);
                }
                lastAttach = now;
            }
            IntPtr foreground = Native.GetForegroundWindow();
            bool canRoute = cabinets.Any(cabinet => cabinet.Window == foreground) &&
                cabinets.All(cabinet => !Native.IsIconic(cabinet.Window) && Desktop.IsCabinetReady(cabinet.Window));
            if (!canRoute)
            {
                if (routing)
                {
                    foreach (var cabinet in cabinets) cabinet.ReleaseAll();
                    foreach (var sight in sights) sight.HideSprite();
                    heldModifiers.Clear();
                    Unclip();
                    if (layout != null) SetCabinetOrder(false);
                }
                routing = false;
                lastPoll = 0;
                return false;
            }
            if (!routing && layout != null) SetCabinetOrder(true);
            routing = true;
            routedForeground = foreground;
            long timestamp = Stopwatch.GetTimestamp();
            double seconds = lastPoll == 0 ? 0 : Math.Min(0.05, (timestamp - lastPoll) / (double)Stopwatch.Frequency);
            lastPoll = timestamp;
            for (int index = 0; index < cabinets.Length; index++)
            {
                Cabinet cabinet = cabinets[index];
                cabinet.Bounds = Native.ClientBounds(cabinet.Window);
                cabinet.PollKeyboard(seconds);
                cabinet.PollGamepad(now, seconds);
                cabinet.FlushAim();
                if (cabinet.UsesVectorSight && cabinet.SightVisible && cabinet.Bounds.Width > 0)
                    sights[index].ShowSprite(cabinet.SightPosition, cabinet.Bounds.Height, keepAboveCabinet: true);
                else sights[index].HideSprite();
            }
            primary = Screen.PrimaryScreen.Bounds;
            desktop = SystemInformation.VirtualScreen;
            if (layout == null) return true;
            Rectangle bounds = cabinets[0].Window == foreground ? cabinets[0].Bounds : cabinets[1].Bounds;
            if (clippedWindow != foreground || bounds != clippedBounds)
            {
                Unclip();
                if (!bounds.IsEmpty && Native.GetClipCursor(out previousClip))
                {
                    var target = new Native.Rect { Left = bounds.Left, Top = bounds.Top, Right = bounds.Right, Bottom = bounds.Bottom };
                    if (Native.ClipCursor(ref target))
                    {
                        clippedWindow = foreground;
                        clippedBounds = bounds;
                    }
                }
            }
            return true;
        }

        private int Modifiers
        {
            get
            {
                return (heldModifiers.Contains(160) || heldModifiers.Contains(161) ? 1 : 0) |
                    (heldModifiers.Contains(162) || heldModifiers.Contains(163) ? 2 : 0) |
                    (heldModifiers.Contains(164) || heldModifiers.Contains(165) ? 4 : 0);
            }
        }

        private void Keyboard(IntPtr handle)
        {
            Native.KeyboardPacket packet;
            uint size = (uint)Marshal.SizeOf(typeof(Native.KeyboardPacket));
            if (Native.GetRawInputData(handle, RawInputUiCommand.RID_INPUT, out packet, ref size, Native.HeaderSize) == UInt32.MaxValue) return;
            int key = packet.Key;
            bool down = (packet.Flags & 1) == 0;
            if (RouteTrigger(packet.Header.hDevice, key, down)) return;
            int extended = (packet.Flags & 2) == 0 ? 0 : 1;
            if (key == 16) key = packet.MakeCode == 0x36 ? 161 : 160;
            if (key == 17) key = 162 + extended;
            if (key == 18) key = 164 + extended;
            if (key >= 160 && key <= 165)
            {
                if (down) heldModifiers.Add(key); else heldModifiers.Remove(key);
                return;
            }
            foreach (var cabinet in cabinets) cabinet.Key(key, Modifiers, down);
        }

        private Rectangle SingleDisplayArea(Cabinet cabinet)
        {
            return String.IsNullOrEmpty(cabinet.Profile.DisplayId) ? primary : cabinet.Bounds;
        }

        private void Mouse(Cabinet cabinet, IntPtr handle, IntPtr device)
        {
            RawInputDataMouse packet;
            if (!Native.ReadMouse(handle, out packet)) return;
            RawMouse mouse = packet.data;
            HandleMousePacket(cabinet, device, mouse);
        }

        private void HandleMousePacket(Cabinet cabinet, IntPtr device, RawMouse mouse)
        {
            // A trigger-only interface has no aim cabinet. Never use the foreground
            // cabinet as a substitute, even if Windows clipped the shared pointer.
            if (cabinet != null)
            {
                bool relative = ((int)mouse.usFlags & 1) == 0;
                Rectangle area = ((int)mouse.usFlags & 2) != 0 ? desktop : SingleDisplayArea(cabinet);
                if (!relative) ++cabinet.AbsolutePackets;
                // Ignore a saturated lower-right sample from a Sinden, but
                // always process its button transitions below.
                if (!relative && mouse.lLastX == 65535 && mouse.lLastY == 65535 && cabinet.IsSinden)
                    ++cabinet.CornerPackets;
                else cabinet.PointAt(mouse.lLastX, mouse.lLastY, area, relative);
            }
            int buttons = (int)mouse.usButtonFlags;
            for (int index = 0; index < MouseKeys.Length; index++)
            {
                int key = MouseKeys[index];
                if ((buttons & (1 << (index * 2))) != 0 && !RouteTrigger(device, key, true) && cabinet != null)
                    cabinet.Key(key, Modifiers, true);
                if ((buttons & (2 << (index * 2))) != 0 && !RouteTrigger(device, key, false) && cabinet != null)
                    cabinet.Key(key, Modifiers, false);
            }
        }

        private static int HidAxis(int value, int minimum, int maximum)
        {
            return (int)Math.Round((value - (double)minimum) * 65535.0 / (maximum - (double)minimum));
        }

        private void LightGun(Cabinet cabinet, IntPtr handle)
        {
            var controller = cabinet.Device.Controller;
            controller.ProcessRawInputData(handle);
            if (controller.Axis_X_Max > controller.Axis_X_Min && controller.Axis_Y_Max > controller.Axis_Y_Min)
                cabinet.PointAt(HidAxis(controller.Computed_X, controller.Axis_X_Min, controller.Axis_X_Max),
                    HidAxis(controller.Computed_Y, controller.Axis_Y_Min, controller.Axis_Y_Max), SingleDisplayArea(cabinet), false);
            bool[] buttons = controller.Hid_Buttons;
            for (int index = 0; buttons != null && index < Math.Min(buttons.Length, MouseKeys.Length); index++)
                cabinet.Key(MouseKeys[index], Modifiers, buttons[index]);
        }

        protected override void WndProc(ref Message message)
        {
            if (message.Msg == 0xFE)
            {
                if (message.WParam.ToInt32() == 2)
                    foreach (var cabinet in cabinets) cabinet.ReleaseAll();
                RefreshDevices(false);
            }
            if (message.Msg == 0xFF && ((routing && Native.GetForegroundWindow() == routedForeground) || UpdateStatus()))
            {
                RawInputHeader header;
                if (Native.ReadHeader(message.LParam, out header))
                {
                    if (header.dwType == RawInputDeviceType.RIM_TYPEKEYBOARD) Keyboard(message.LParam);
                    else if (header.dwType == RawInputDeviceType.RIM_TYPEMOUSE)
                    {
                        Cabinet owner = null;
                        foreach (var candidate in cabinets)
                            if (candidate.Device != null && candidate.Device.Controller != null &&
                                candidate.Device.Controller.DeviceHandle == header.hDevice) { owner = candidate; break; }
                        Mouse(owner, message.LParam, header.hDevice);
                    }
                    else foreach (var cabinet in cabinets)
                    {
                        if (cabinet.Device == null || cabinet.Device.Controller == null || cabinet.Device.Controller.DeviceHandle != header.hDevice) continue;

                        LightGun(cabinet, message.LParam);
                        break;
                    }
                }
            }
            base.WndProc(ref message);
        }

        public void Dispose()
        {
            timer.Dispose();
            foreach (var cabinet in cabinets) cabinet.ReleaseAll();
            foreach (var sight in sights) sight.Dispose();
            Unclip();
            if (routing && layout != null) SetCabinetOrder(false);
            if (background != null) background.Dispose();
            DestroyHandle();
        }
    }

    internal static class Program
    {
        [STAThread]
        private static int Main(string[] args)
        {
            if (args.Length != 4) return 2;
            try
            {
                Native.SetThreadDpiAwarenessContext(new IntPtr(-4));
                Application.SetUnhandledExceptionMode(UnhandledExceptionMode.ThrowException);
                var windows = new[] { new IntPtr(Int64.Parse(args[0], CultureInfo.InvariantCulture)),
                    new IntPtr(Int64.Parse(args[1], CultureInfo.InvariantCulture)) }.Where(window => window != IntPtr.Zero).ToArray();
                var profiles = new JavaScriptSerializer().Deserialize<PlayerProfile[]>(File.ReadAllText(args[2]));
                if (windows.Length == 0 || profiles.Length != windows.Length ||
                    (profiles.Length == 2 && String.Equals(profiles[0].DevicePath, profiles[1].DevicePath, StringComparison.OrdinalIgnoreCase)))
                    throw new InvalidOperationException("Choose a different aim device for each player.");
                using (var router = new Router(windows, profiles))
                {
                    try { Application.Run(); }
                    finally { router.SaveDiagnostics(args[3]); }
                }
                return 0;
            }
            catch (Exception error)
            {
                File.WriteAllText(args[3], error.ToString());
                return 1;
            }
        }
    }
}
