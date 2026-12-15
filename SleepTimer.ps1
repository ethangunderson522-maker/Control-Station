param([switch]$Tray)
# Control Station (formerly Sleep Timer) - screen off / sleep timers, routines, monitor brightness, and RGB lights via OpenRGB (Windows)
# Runs on any Windows PC: hardware features (light ring, OpenRGB lights, DDC/CI or laptop brightness) only show up when the PC has them.

# Build number. When version.txt on the GitHub repo's main branch says a higher number, that build gets installed automatically.
$AppVersion = 25
# GitHub owner/repo that publishes updates (empty = no automatic updates)
$UpdateRepo = 'ethangunderson522-maker/control-station'

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
public static class Pwr {
  [StructLayout(LayoutKind.Sequential)]
  struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }
  [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
  [DllImport("kernel32.dll")] static extern uint GetTickCount();
  [DllImport("user32.dll")] public static extern IntPtr PostMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, int dx, int dy, uint d, UIntPtr e);
  [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int val, int size);
  [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
  public static void ScreenOff() { PostMessage((IntPtr)0xFFFF, 0x0112, (IntPtr)0xF170, (IntPtr)2); }
  public static void ScreenOn() {
    PostMessage((IntPtr)0xFFFF, 0x0112, (IntPtr)0xF170, (IntPtr)(-1));
    mouse_event(1, 1, 0, 0, UIntPtr.Zero);
    mouse_event(1, -1, 0, 0, UIntPtr.Zero);
  }
  public static uint Now() { return GetTickCount(); }
  public static bool InputSince(uint tick, uint graceMs) {
    LASTINPUTINFO l = new LASTINPUTINFO();
    l.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
    if (!GetLastInputInfo(ref l)) return false;
    return unchecked((int)(l.dwTime - tick)) > (int)graceMs;
  }
  public static void DarkTitleBar(IntPtr hwnd) {
    int on = 1;
    if (DwmSetWindowAttribute(hwnd, 20, ref on, 4) != 0) DwmSetWindowAttribute(hwnd, 19, ref on, 4);
  }
}

// Writes the taskbar grouping ID into a shortcut so the pinned icon and the running window are the same button
public static class LinkId {
  [ComImport, Guid("00021401-0000-0000-C000-000000000046")] class CShellLink {}
  [ComImport, InterfaceType(ComInterfaceType.InterfaceIsIUnknown), Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99")]
  interface IPropertyStore {
    [PreserveSig] int GetCount(out uint c);
    [PreserveSig] int GetAt(uint i, out PROPERTYKEY k);
    [PreserveSig] int GetValue(ref PROPERTYKEY k, out PROPVARIANT v);
    [PreserveSig] int SetValue(ref PROPERTYKEY k, ref PROPVARIANT v);
    [PreserveSig] int Commit();
  }
  [StructLayout(LayoutKind.Sequential, Pack = 4)] public struct PROPERTYKEY { public Guid fmtid; public uint pid; }
  [StructLayout(LayoutKind.Explicit)] public struct PROPVARIANT {
    [FieldOffset(0)] public ushort vt; [FieldOffset(8)] public IntPtr p; [FieldOffset(16)] public long pad2;
  }
  public static void Set(string lnkPath, string appId) {
    object link = new CShellLink();
    ((IPersistFile)link).Load(lnkPath, 2);
    IPropertyStore store = (IPropertyStore)link;
    PROPERTYKEY key = new PROPERTYKEY(); key.fmtid = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"); key.pid = 5;
    PROPVARIANT pv = new PROPVARIANT(); pv.vt = 31; pv.p = Marshal.StringToCoTaskMemUni(appId);
    store.SetValue(ref key, ref pv); store.Commit();
    ((IPersistFile)link).Save(lnkPath, true);
    Marshal.FreeCoTaskMem(pv.p);
    Marshal.ReleaseComObject(link);
  }
}
"@

# Flat slider: blue filled bar on the left, a white dot where you are, grey for the rest
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
public class FlatSlider : Control {
  int min = 0, max = 100, val = 0;
  bool drag;
  public int SmallChange = 1, LargeChange = 10;
  public Color FillColor = Color.FromArgb(30, 144, 255);
  public Color RestColor = Color.FromArgb(180, 183, 192);
  public Color DotColor = Color.White;
  public event EventHandler ValueChanged;
  const int Pad = 10;
  public FlatSlider() {
    SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint |
             ControlStyles.ResizeRedraw | ControlStyles.Selectable | ControlStyles.SupportsTransparentBackColor, true);
    Cursor = Cursors.Hand; TabStop = false;
  }
  public int Minimum { get { return min; } set { min = value; if (val < min) val = min; Invalidate(); } }
  public int Maximum { get { return max; } set { max = value; if (val > max) val = max; Invalidate(); } }
  public int Value {
    get { return val; }
    set { int v = Math.Max(min, Math.Min(max, value)); if (v != val) { val = v; Invalidate(); if (ValueChanged != null) ValueChanged(this, EventArgs.Empty); } }
  }
  int XFor(int v) { int w = Width - 2 * Pad; return Pad + (max > min ? (int)Math.Round((double)(v - min) * w / (max - min)) : 0); }
  int VFor(int x) { int w = Math.Max(1, Width - 2 * Pad); return min + (int)Math.Round((double)(x - Pad) * (max - min) / w); }
  protected override void OnEnabledChanged(EventArgs e) { base.OnEnabledChanged(e); Invalidate(); }
  protected override void OnPaint(PaintEventArgs e) {
    Graphics g = e.Graphics; g.SmoothingMode = SmoothingMode.AntiAlias;
    int cy = Height / 2, x = XFor(val), a = Enabled ? 255 : 90;
    using (Pen rest = new Pen(Color.FromArgb(a, RestColor), 6)) { rest.StartCap = LineCap.Round; rest.EndCap = LineCap.Round; g.DrawLine(rest, Pad, cy, Width - Pad, cy); }
    if (x > Pad) using (Pen fill = new Pen(Color.FromArgb(a, FillColor), 6)) { fill.StartCap = LineCap.Round; fill.EndCap = LineCap.Round; g.DrawLine(fill, Pad, cy, x, cy); }
    if (Enabled) using (SolidBrush dot = new SolidBrush(FillColor)) { g.FillEllipse(dot, x - 9, cy - 9, 18, 18); }
  }
  protected override void OnMouseDown(MouseEventArgs e) { base.OnMouseDown(e); if (e.Button == MouseButtons.Left) { drag = true; Capture = true; Value = VFor(e.X); } }
  protected override void OnMouseMove(MouseEventArgs e) { base.OnMouseMove(e); if (drag) Value = VFor(e.X); }
  protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); drag = false; Capture = false; }
  protected override void OnMouseWheel(MouseEventArgs e) { base.OnMouseWheel(e); Value += Math.Sign(e.Delta) * SmallChange; HandledMouseEventArgs h = e as HandledMouseEventArgs; if (h != null) h.Handled = true; }
  protected override bool IsInputKey(Keys k) { return k == Keys.Left || k == Keys.Right || k == Keys.Up || k == Keys.Down || base.IsInputKey(k); }
  protected override void OnKeyDown(KeyEventArgs e) {
    base.OnKeyDown(e);
    if (e.KeyCode == Keys.Left || e.KeyCode == Keys.Down) Value -= SmallChange;
    else if (e.KeyCode == Keys.Right || e.KeyCode == Keys.Up) Value += SmallChange;
    else if (e.KeyCode == Keys.PageDown) Value -= LargeChange;
    else if (e.KeyCode == Keys.PageUp) Value += LargeChange;
  }
}
"@

# Smooth (anti-aliased) rounded controls
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
public static class Shapes {
  public static GraphicsPath Round(RectangleF r, float rad) {
    GraphicsPath p = new GraphicsPath();
    float d = Math.Min(rad * 2, Math.Min(r.Width, r.Height));
    if (d < 1) { p.AddRectangle(r); return p; }
    p.AddArc(r.X, r.Y, d, d, 180, 90);
    p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
    p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
    p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
    p.CloseFigure();
    return p;
  }
  public static Color Behind(Control c) {
    Control p = c.Parent;
    while (p != null && p.BackColor.A < 255) p = p.Parent;
    return p == null ? Color.Black : p.BackColor;
  }
  public static void PaintRoundBack(Control c, Graphics g, int radius, Color border) {
    g.Clear(Behind(c));
    g.SmoothingMode = SmoothingMode.AntiAlias;
    using (GraphicsPath path = Round(new RectangleF(0, 0, c.Width - 1, c.Height - 1), radius))
    using (SolidBrush b = new SolidBrush(c.BackColor)) {
      g.FillPath(b, path);
      if (border.A > 0) using (Pen pen = new Pen(border, 1)) g.DrawPath(pen, path);
    }
  }
}
public class RoundPanel : Panel {
  public int Radius = 16;
  public Color Border = Color.Empty;
  public RoundPanel() {
    SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
  }
  protected override void OnPaintBackground(PaintEventArgs e) { Shapes.PaintRoundBack(this, e.Graphics, Radius, Border); }
}
public class RoundTable : TableLayoutPanel {
  public int Radius = 10;
  public RoundTable() {
    SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
  }
  protected override void OnPaintBackground(PaintEventArgs e) { Shapes.PaintRoundBack(this, e.Graphics, Radius, Color.Empty); }
}
public class RoundButton : Button {
  public int Radius = 10;
  bool hover, down;
  public RoundButton() {
    SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
    FlatStyle = FlatStyle.Flat; FlatAppearance.BorderSize = 0;
  }
  protected override void OnMouseEnter(EventArgs e) { hover = true; Invalidate(); base.OnMouseEnter(e); }
  protected override void OnMouseLeave(EventArgs e) { hover = false; down = false; Invalidate(); base.OnMouseLeave(e); }
  protected override void OnMouseDown(MouseEventArgs e) { down = true; Invalidate(); base.OnMouseDown(e); }
  protected override void OnMouseUp(MouseEventArgs e) { down = false; Invalidate(); base.OnMouseUp(e); }
  protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }
  protected override void OnPaint(PaintEventArgs e) {
    Graphics g = e.Graphics;
    g.Clear(Shapes.Behind(this));
    g.SmoothingMode = SmoothingMode.AntiAlias;
    Color fill = BackColor;
    if (Enabled && down && !FlatAppearance.MouseDownBackColor.IsEmpty) fill = FlatAppearance.MouseDownBackColor;
    else if (Enabled && hover && !FlatAppearance.MouseOverBackColor.IsEmpty) fill = FlatAppearance.MouseOverBackColor;
    int bw = FlatAppearance.BorderSize;
    RectangleF r = new RectangleF(0, 0, Width - 1, Height - 1);
    using (GraphicsPath path = Shapes.Round(r, Radius))
    using (SolidBrush b = new SolidBrush(fill)) g.FillPath(b, path);
    if (bw > 0 && FlatAppearance.BorderColor.A > 0) {
      float h = bw / 2f;
      RectangleF br = new RectangleF(h, h, Width - 1 - bw, Height - 1 - bw);
      using (GraphicsPath bp = Shapes.Round(br, Math.Max(2, Radius - h)))
      using (Pen pen = new Pen(FlatAppearance.BorderColor, bw)) g.DrawPath(pen, bp);
    }
    if (!string.IsNullOrEmpty(Text)) {
      Rectangle tr = new Rectangle(Padding.Left, Padding.Top, Width - Padding.Horizontal, Height - Padding.Vertical);
      TextFormatFlags f = TextFormatFlags.NoPrefix;
      switch (TextAlign) {
        case ContentAlignment.TopLeft: case ContentAlignment.MiddleLeft: case ContentAlignment.BottomLeft: f |= TextFormatFlags.Left; break;
        case ContentAlignment.TopRight: case ContentAlignment.MiddleRight: case ContentAlignment.BottomRight: f |= TextFormatFlags.Right; break;
        default: f |= TextFormatFlags.HorizontalCenter; break;
      }
      if (Text.IndexOf('\n') >= 0) {
        Size sz = TextRenderer.MeasureText(g, Text, Font, tr.Size, f);
        tr = new Rectangle(tr.X, tr.Y + Math.Max(0, (tr.Height - sz.Height) / 2), tr.Width, sz.Height);
      } else { f |= TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis; }
      Color fc = Enabled ? ForeColor : Color.FromArgb(120, ForeColor);
      TextRenderer.DrawText(g, Text, Font, tr, fc, f);
    }
  }
}
"@

# Monitor brightness over DDC/CI (dxva2), or Windows (WMI) brightness for a laptop's built-in screen.
# All monitor calls run on one background thread because they are slow.
Add-Type -ReferencedAssemblies System.Management @"
using System;
using System.Collections.Generic;
using System.Management;
using System.Runtime.InteropServices;
using System.Threading;
public class DdcMon {
  public string Device = "";
  public string DevId = "";
  public string Desc = "";
  public bool Primary;
  public int Left;
  public static readonly IntPtr None = new IntPtr(-1);   // 0 is a real handle: Windows often gives it to the first monitor
  public IntPtr Handle = None;
  public int Cur = -1;
  public int Max = 100;
  public bool Ok;
  public string Error = "";
  public int LastSet;
  public int Target = -1;
  public int VerifyAt;
  public int Retries;
  public int RingMax, RingTarget = -1, RingStep, RingAt;   // follow-up checks after a ring change
  public int Ring = -1;   // Samsung Odyssey rear light ring (VCP 0xF8): -1 not a Samsung / no reply, 0 off, 1 on
  public int Power = 1;   // screen power set by this app over DDC/CI (VCP 0xD6): 1 on, 0 off
  public string Model = "";   // PnP model code from the device ID, e.g. SAM7193
  public bool HasRing;        // monitor library says it has a light ring (VCP 0xF8)
  public bool Cover;          // monitor library says: turn off with a black full-screen cover, not DDC power
  public bool Wmi;            // brightness goes through Windows (laptop built-in screen), not DDC/CI
}
public static class Ddc {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct PHYSICAL_MONITOR { public IntPtr h; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string desc; }
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int l; public int t; public int r; public int b; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct MONITORINFOEX {
    public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string szDevice;
  }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct DISPLAY_DEVICE {
    public int cb;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string DeviceName;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceString;
    public int StateFlags;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceID;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DeviceKey;
  }
  delegate bool MonitorEnumProc(IntPtr hMon, IntPtr hdc, ref RECT r, IntPtr data);
  [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorEnumProc cb, IntPtr data);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr hMon, ref MONITORINFOEX mi);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string dev, uint i, ref DISPLAY_DEVICE dd, uint flags);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr hMon, out uint n);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr hMon, uint n, [Out] PHYSICAL_MONITOR[] arr);
  [DllImport("dxva2.dll")] static extern bool DestroyPhysicalMonitor(IntPtr h);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr h, byte code, IntPtr type, out uint cur, out uint max);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool SetVCPFeature(IntPtr h, byte code, uint val);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool GetMonitorBrightness(IntPtr h, out uint min, out uint cur, out uint max);
  [DllImport("dxva2.dll", SetLastError = true)] static extern bool SetMonitorBrightness(IntPtr h, uint val);

  static readonly object gate = new object();
  static AutoResetEvent signal = new AutoResetEvent(false);
  static Thread worker;
  static bool scanWanted;
  static int[] wants = new int[16];
  static DdcMon[] mons = new DdcMon[0];
  static List<IntPtr> found;
  public static int Version;
  public static bool Busy;
  static List<string> logs = new List<string>();
  static void L(string msg) { lock (gate) { if (logs.Count < 50) logs.Add(msg); } }
  public static string[] TakeLog() { lock (gate) { string[] a = logs.ToArray(); logs.Clear(); return a; } }

  public static DdcMon[] Monitors { get { lock (gate) { return (DdcMon[])mons.Clone(); } } }

  public static void Start() {
    if (worker != null) return;
    for (int i = 0; i < wants.Length; i++) { wants[i] = -1; powerWants[i] = -1; }
    scanWanted = true;
    worker = new Thread(Loop);
    worker.IsBackground = true;
    worker.Start();
    signal.Set();
    try {
      Microsoft.Win32.SystemEvents.DisplaySettingsChanged += delegate(object s, EventArgs e) { Rescan(); };
      Microsoft.Win32.SystemEvents.PowerModeChanged += delegate(object s, Microsoft.Win32.PowerModeChangedEventArgs e) {
        if (e.Mode == Microsoft.Win32.PowerModes.Resume) Rescan();
      };
    } catch {}
  }
  public static void Rescan() { lock (gate) { scanWanted = true; } signal.Set(); }
  public static void Want(int idx, int pct) {
    if (idx < 0 || idx >= wants.Length) return;
    if (pct < 0) pct = 0; if (pct > 100) pct = 100;
    lock (gate) { wants[idx] = pct; }
    signal.Set();
  }
  static int[] powerWants = new int[16];
  static HashSet<string> noPower = new HashSet<string>();   // monitors that accept D6 but ignore it (the Odyssey)
  static List<int> fallbacks = new List<int>();
  // The Odyssey G60SD takes D6 but ignores it (tested 2026-12-12), so Samsungs go straight to the black screen
  public static bool PowerUnsupported(int idx) {
    lock (gate) {
      if (idx < 0 || idx >= mons.Length) return false;
      DdcMon m = mons[idx];
      return m.Cover || m.Wmi || m.Handle == DdcMon.None || noPower.Contains(m.DevId + m.Device);
    }
  }
  // Model codes (from the monitor library) that have a light ring / that turn off with a black cover
  static HashSet<string> ringModels = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
  static HashSet<string> coverModels = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
  public static void SetModels(string[] ring, string[] cover) {
    lock (gate) {
      ringModels = new HashSet<string>(ring ?? new string[0], StringComparer.OrdinalIgnoreCase);
      coverModels = new HashSet<string>(cover ?? new string[0], StringComparer.OrdinalIgnoreCase);
    }
    Rescan();
  }
  public static string ModelOf(string devId) {
    string s = devId ?? ""; if (s.StartsWith(@"\\?\")) s = s.Substring(4);
    string[] p = s.Split('#');
    return p.Length >= 2 ? p[1].ToUpperInvariant() : "";
  }
  public static bool AnyRing { get { lock (gate) { foreach (DdcMon m in mons) if (m.HasRing) return true; } return false; } }
  public static int[] TakeFallbacks() { lock (gate) { int[] a = fallbacks.ToArray(); fallbacks.Clear(); return a; } }
  // Screen power over DDC/CI (VCP 0xD6 "power mode": 1 = on, 4 = DPM off, 5 = power off)
  public static void WantPower(int idx, bool on) {
    if (idx < 0 || idx >= powerWants.Length) return;
    lock (gate) { powerWants[idx] = on ? 1 : 0; }
    signal.Set();
  }
  static void ApplyPower(DdcMon m, int on, int idx) {
    if (m.Handle == DdcMon.None) return;
    int gap = Environment.TickCount - m.LastSet;
    if (gap >= 0 && gap < 300) Thread.Sleep(300 - gap);
    bool ok = false; uint sent = 0; int code = 0;
    uint[] vals = on == 1 ? new uint[] { 1, 1, 1 } : new uint[] { 4, 4, 5 };
    for (int t = 0; t < vals.Length && !ok; t++) {
      sent = vals[t];
      ok = SetVCPFeature(m.Handle, 0xD6, sent);
      if (!ok) { code = Marshal.GetLastWin32Error(); Thread.Sleep(250); }
    }
    m.LastSet = Environment.TickCount;
    if (!ok) {
      L("ddc: " + Name(m) + " screen " + (on == 1 ? "on" : "off") + " failed, code " + code);
      lock (gate) { Version++; }
      return;
    }
    m.Power = on;
    Thread.Sleep(1500);
    uint cur, max; string back = "no reply";
    bool replied = GetVCPFeatureAndVCPFeatureReply(m.Handle, 0xD6, IntPtr.Zero, out cur, out max);
    if (replied) back = cur.ToString();
    L("ddc: " + Name(m) + " screen " + (on == 1 ? "on" : "off") + " sent (D6=" + sent + "), reads back " + back);
    if (on == 0 && replied && cur != 4 && cur != 5) {
      // Still answering and not in a power-off mode: this monitor ignores the command. The app blacks the screen out instead.
      m.Power = 1;
      lock (gate) { noPower.Add(m.DevId + m.Device); fallbacks.Add(idx); Version++; }
      L("ddc: " + Name(m) + " ignores screen off, using a black screen instead");
      return;
    }
    if (on == 1) { try { Read(m); } catch {} }
    lock (gate) { Version++; }
  }
  static int ringWant = -1;
  static bool ringBusy;
  public static bool RingBusy { get { lock (gate) { return ringBusy; } } }
  public static void WantRing(bool on) { lock (gate) { ringWant = on ? 1 : 0; ringBusy = true; } signal.Set(); }
  // Wait for a queued ring change to reach the monitor (used before the screen or PC goes off)
  public static bool WaitRing(int ms) {
    int t0 = Environment.TickCount;
    while (RingBusy) { if (Environment.TickCount - t0 >= ms) return false; Thread.Sleep(30); }
    return true;
  }
  public static int RingState { get { lock (gate) { foreach (DdcMon m in mons) if (m.Ring >= 0) return m.Ring; } return -1; } }
  // Two matching reads in a row. When another program is talking to the monitor, a single read can come back with a
  // different setting's answer (brightness 0 would look like "ring off"), so the max has to match too.
  static int RingNow(DdcMon m) {
    int last = -1;
    for (int t = 0; t < 8; t++) {
      uint cur, max; int got = -1;
      if (GetVCPFeatureAndVCPFeatureReply(m.Handle, 0xF8, IntPtr.Zero, out cur, out max) && max > 0 && cur <= max && (m.RingMax == 0 || max == m.RingMax)) {
        got = cur > 0 ? 1 : 0;
        if (got == last) { m.RingMax = (int)max; return got; }
      }
      last = got;
      Thread.Sleep(80);
    }
    return -1;
  }
  static void ReadRing(DdcMon m) { m.Ring = (!m.HasRing || m.Handle == DdcMon.None) ? -1 : RingNow(m); }
  static void SendRing(DdcMon m, int on) {
    int gap = Environment.TickCount - m.LastSet;
    if (gap >= 0 && gap < 300) Thread.Sleep(300 - gap);
    if (!SetVCPFeature(m.Handle, 0xF8, (uint)on)) L("ddc: " + Name(m) + " light ring set failed, code " + Marshal.GetLastWin32Error());
    m.LastSet = Environment.TickCount;
    Thread.Sleep(400);
  }
  // The Odyssey G60SD answers VCP 0xF8 for its Core Lighting ring: 0 = off, 1 = on (found by diffing reads around an OSD toggle)
  static readonly int[] ringChecks = { 2000, 5000, 10000, 15000 };
  static void ApplyRing(DdcMon m, int on) {
    if (!m.HasRing || m.Handle == DdcMon.None) return;
    string word = on == 1 ? "on" : "off";
    int got = -1, tries = 0;
    while (tries < 4 && got != on) { tries++; SendRing(m, on); got = RingNow(m); }
    if (got >= 0) m.Ring = got;
    L("ddc: light ring " + word + (got == on ? " confirmed" : " NOT confirmed, reads " + got) + " after " + tries + (tries == 1 ? " try" : " tries"));
    m.RingTarget = on; m.RingStep = 0; m.RingAt = Environment.TickCount + ringChecks[0];
  }
  // Look again a few times over the next half minute and resend if the monitor went back
  static void CheckRing(DdcMon m) {
    int got = RingNow(m);
    if (got >= 0 && got != m.RingTarget) {
      L("ddc: light ring went back to " + (got == 1 ? "on" : "off") + ", resending");
      SendRing(m, m.RingTarget); got = RingNow(m);
    }
    if (got >= 0) m.Ring = got;
    m.RingStep++;
    if (m.RingStep >= ringChecks.Length) { m.RingTarget = -1; lock (gate) { Version++; } }
    else m.RingAt = Environment.TickCount + ringChecks[m.RingStep];
  }
  public static void WantAll(int pct) {
    int n; lock (gate) { n = mons.Length; }
    for (int i = 0; i < n; i++) Want(i, pct);
  }

  static void Loop() {
    while (true) {
      bool did = false;
      bool scan;
      lock (gate) { scan = scanWanted; scanWanted = false; }
      if (scan) { Busy = true; try { DoScan(); } catch {} Busy = false; did = true; }
      DdcMon[] list; lock (gate) { list = mons; }
      for (int i = 0; i < list.Length && i < wants.Length; i++) {
        int w;
        lock (gate) { w = wants[i]; wants[i] = -1; }
        if (w < 0) continue;
        try { Apply(list[i], w); } catch {}
        did = true;
      }
      for (int i = 0; i < list.Length && i < powerWants.Length; i++) {
        int pw;
        lock (gate) { pw = powerWants[i]; powerWants[i] = -1; }
        if (pw < 0) continue;
        try { ApplyPower(list[i], pw, i); } catch {}
        did = true;
      }
      int rw; lock (gate) { rw = ringWant; ringWant = -1; }
      if (rw >= 0) { foreach (DdcMon m in list) { try { ApplyRing(m, rw); } catch {} } lock (gate) { ringBusy = ringWant >= 0; Version++; } did = true; }
      if (!did) {
        bool pending = false;
        foreach (DdcMon m in list) {
          if (m.RingTarget >= 0) {
            if (Environment.TickCount - m.RingAt >= 0) { try { CheckRing(m); } catch { m.RingTarget = -1; } }
            pending = true;
          }
          if (m.Target < 0) continue;
          if (Environment.TickCount - m.VerifyAt >= 0) { try { Verify(m); } catch {} }
          if (m.Target >= 0) pending = true;
        }
        // A laptop screen also changes with its brightness keys: look every few seconds
        if (Environment.TickCount - wmiPollAt >= 0) {
          wmiPollAt = Environment.TickCount + 4000;
          foreach (DdcMon m in list) {
            if (!m.Wmi || m.Target >= 0) continue;
            int old = m.Cur;
            try { WmiRead(m); } catch {}
            if (m.Cur != old) lock (gate) { Version++; }
          }
        }
        signal.WaitOne(pending ? 150 : 5000);
      }
    }
  }

  static int wmiPollAt;
  static bool EnumCb(IntPtr hMon, IntPtr hdc, ref RECT r, IntPtr data) { found.Add(hMon); return true; }

  static void DoScan() {
    DdcMon[] old; lock (gate) { old = mons; }
    foreach (DdcMon o in old) { if (o.Handle != DdcMon.None) { try { DestroyPhysicalMonitor(o.Handle); } catch {} } }
    found = new List<IntPtr>();
    MonitorEnumProc cb = new MonitorEnumProc(EnumCb);
    EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, cb, IntPtr.Zero);
    GC.KeepAlive(cb);
    List<DdcMon> result = new List<DdcMon>();
    foreach (IntPtr hMon in found) {
      MONITORINFOEX mi = new MONITORINFOEX();
      mi.cbSize = Marshal.SizeOf(typeof(MONITORINFOEX));
      if (!GetMonitorInfo(hMon, ref mi)) continue;
      string devId = ""; string devStr = "";
      for (uint j = 0; j < 8; j++) {
        DISPLAY_DEVICE dd = new DISPLAY_DEVICE();
        dd.cb = Marshal.SizeOf(typeof(DISPLAY_DEVICE));
        if (!EnumDisplayDevices(mi.szDevice, j, ref dd, 1)) break;
        if ((dd.StateFlags & 1) != 0 || j == 0) { devId = dd.DeviceID; devStr = dd.DeviceString; if ((dd.StateFlags & 1) != 0) break; }
      }
      uint n;
      if (!GetNumberOfPhysicalMonitorsFromHMONITOR(hMon, out n) || n == 0) {
        DdcMon m0 = new DdcMon(); m0.Device = mi.szDevice; m0.DevId = devId; m0.Desc = devStr;
        m0.Primary = (mi.dwFlags & 1) != 0; m0.Left = mi.rcMonitor.l; m0.Error = "no physical monitor";
        SetFeatures(m0);
        try { WmiRead(m0); } catch {}
        result.Add(m0); continue;
      }
      PHYSICAL_MONITOR[] pms = new PHYSICAL_MONITOR[n];
      if (!GetPhysicalMonitorsFromHMONITOR(hMon, n, pms)) continue;
      for (int k = 0; k < pms.Length; k++) {
        DdcMon m = new DdcMon();
        m.Device = mi.szDevice; m.DevId = devId; m.Desc = string.IsNullOrEmpty(pms[k].desc) ? devStr : pms[k].desc;
        m.Primary = (mi.dwFlags & 1) != 0; m.Left = mi.rcMonitor.l + k; m.Handle = pms[k].h;
        SetFeatures(m);
        Read(m);
        try { ReadRing(m); } catch { m.Ring = -1; }
        foreach (DdcMon o in old) {
          if (o.DevId == m.DevId && o.Device == m.Device && o.Power == 0) {
            uint pc, pm;   // an off screen stays off unless it now says it is on (someone pressed its power button)
            m.Power = (GetVCPFeatureAndVCPFeatureReply(m.Handle, 0xD6, IntPtr.Zero, out pc, out pm) && pc == 1) ? 1 : 0;
          }
        }
        result.Add(m);
      }
    }
    result.Sort(delegate(DdcMon a, DdcMon b) { return a.Left.CompareTo(b.Left); });
    lock (gate) { mons = result.ToArray(); Version++; }
  }

  static void SetFeatures(DdcMon m) {
    m.Model = ModelOf(m.DevId);
    lock (gate) { m.HasRing = ringModels.Contains(m.Model); m.Cover = coverModels.Contains(m.Model); }
  }

  // Laptop built-in screens: Windows brightness (root\WMI WmiMonitorBrightness), matched to the monitor by its device ID
  static string WmiKey(string devId) {
    string s = devId ?? ""; if (s.StartsWith(@"\\?\")) s = s.Substring(4);
    string[] p = s.Split('#');
    return p.Length >= 3 ? (p[0] + "\\" + p[1] + "\\" + p[2]).ToUpperInvariant() : "";
  }
  static ManagementObject WmiFind(DdcMon m, string cls) {
    string key = WmiKey(m.DevId);
    if (key == "") return null;
    using (ManagementObjectSearcher s = new ManagementObjectSearcher(@"root\WMI", "SELECT * FROM " + cls)) {
      foreach (ManagementObject o in s.Get()) {
        string inst = (Convert.ToString(o["InstanceName"]) ?? "").ToUpperInvariant();
        if (inst.StartsWith(key)) return o;
      }
    }
    return null;
  }
  static bool WmiRead(DdcMon m) {
    ManagementObject o = null;
    try { o = WmiFind(m, "WmiMonitorBrightness"); } catch {}   // desktops throw "not supported": no built-in screen
    if (o == null) { if (m.Wmi) { m.Ok = false; m.Error = "Windows brightness not answering"; } return false; }
    m.Cur = Convert.ToInt32(o["CurrentBrightness"]); m.Max = 100; m.Ok = true; m.Wmi = true; m.Error = "";
    return true;
  }
  static bool WmiSet(DdcMon m, int pct) {
    try {
      ManagementObject o = WmiFind(m, "WmiMonitorBrightnessMethods");
      if (o == null) return false;
      o.InvokeMethod("WmiSetBrightness", new object[] { (uint)1, (byte)pct });
      return true;
    } catch (Exception e) { L("wmi brightness: " + e.Message); return false; }
  }

  static void Read(DdcMon m) {
    if (m.Wmi) { WmiRead(m); return; }
    if (WmiRead(m)) return;   // a laptop's built-in screen: Windows brightness first
    uint cur, max, min;
    for (int t = 0; t < 3; t++) {
      if (GetVCPFeatureAndVCPFeatureReply(m.Handle, 0x10, IntPtr.Zero, out cur, out max) && max > 0) {
        m.Max = (int)max; m.Cur = (int)Math.Round(cur * 100.0 / max); m.Ok = true; m.Error = ""; return;
      }
      Thread.Sleep(60);
    }
    if (GetMonitorBrightness(m.Handle, out min, out cur, out max) && max > min) {
      m.Max = (int)max; m.Cur = (int)Math.Round((cur - min) * 100.0 / (max - min)); m.Ok = true; m.Error = ""; return;
    }
    if (WmiRead(m)) return;
    m.Ok = false; m.Error = "no DDC/CI reply (code " + Marshal.GetLastWin32Error() + ")";
  }

  static string Name(DdcMon m) { return m.Device + " (" + m.Desc + ")"; }

  static bool SetRaw(DdcMon m, int pct) {
    if (m.Wmi) return WmiSet(m, pct);
    // Some monitors (Samsung especially) drop DDC commands that arrive too close together
    int gap = Environment.TickCount - m.LastSet;
    if (gap >= 0 && gap < 150) Thread.Sleep(150 - gap);
    uint raw = (uint)Math.Round(pct * m.Max / 100.0);
    bool ok = false;
    for (int t = 0; t < 3 && !ok; t++) {
      ok = SetVCPFeature(m.Handle, 0x10, raw);
      if (!ok) Thread.Sleep(100);
    }
    if (!ok) ok = SetMonitorBrightness(m.Handle, (uint)pct);
    m.LastSet = Environment.TickCount;
    return ok;
  }

  static void Apply(DdcMon m, int pct) {
    if (m.Handle == DdcMon.None && !m.Wmi) return;
    bool ok = SetRaw(m, pct);
    if (ok) { m.Cur = pct; m.Ok = true; m.Error = ""; m.Target = pct; m.Retries = 0; m.VerifyAt = Environment.TickCount + 700; }
    else {
      m.Error = "set failed (code " + Marshal.GetLastWin32Error() + ")";
      L("ddc: " + Name(m) + " set " + pct + "% failed, code " + Marshal.GetLastWin32Error());
      lock (gate) { Version++; }
    }
  }

  // After a change, read the monitor back; if it ignored the command, send it again (twice at most)
  static void Verify(DdcMon m) {
    if (m.Wmi) { m.Target = -1; return; }
    int want = m.Target;
    uint cur, max;
    int got = -1;
    for (int t = 0; t < 2 && got < 0; t++) {
      if (GetVCPFeatureAndVCPFeatureReply(m.Handle, 0x10, IntPtr.Zero, out cur, out max) && max > 0) got = (int)Math.Round(cur * 100.0 / max);
      else Thread.Sleep(100);
    }
    if (got < 0) { L("ddc: " + Name(m) + " no reply when checking brightness"); m.Target = -1; return; }
    if (Math.Abs(got - want) <= 1) { m.Target = -1; return; }
    if (m.Retries < 2) {
      m.Retries++;
      L("ddc: " + Name(m) + " reads " + got + "% after setting " + want + "%, resending");
      SetRaw(m, want);
      m.VerifyAt = Environment.TickCount + 700;
    } else {
      L("ddc: " + Name(m) + " keeps reading " + got + "% instead of " + want + "%");
      m.Cur = got; m.Error = "monitor ignored the change"; m.Target = -1;
      lock (gate) { Version++; }
    }
  }
}
"@

# Show desktop on one monitor: minimize the app windows on it without activating anything, and put them back later
Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
public static class Desk {
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] struct RECT { public int l, t, r, b; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  struct MI { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string szDevice; }
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int idx);
  [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder sb, int n);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, uint flags);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr m, ref MI mi);
  [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr h, int cmd);
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int v, int size);
  static readonly string[] shell = { "Progman", "WorkerW", "Shell_TrayWnd", "Shell_SecondaryTrayWnd" };
  static string MonDevice(IntPtr h) {
    IntPtr m = MonitorFromWindow(h, 2);
    MI mi = new MI(); mi.cbSize = Marshal.SizeOf(typeof(MI));
    return GetMonitorInfo(m, ref mi) ? mi.szDevice : "";
  }
  // Windows on that monitor, top of the stack first. Skips our own windows, the taskbar/desktop, tool windows, hidden (cloaked) ones and owned popups.
  public static IntPtr[] Hide(string device) {
    uint me = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
    List<IntPtr> list = new List<IntPtr>();
    EnumProc cb = delegate(IntPtr h, IntPtr l) {
      try {
        if (!IsWindowVisible(h) || IsIconic(h) || GetWindowTextLength(h) == 0) return true;
        if (GetWindow(h, 4) != IntPtr.Zero) return true;
        if ((GetWindowLong(h, -20) & 0x80) != 0 && !TabHide.IsHidden(h)) return true;
        int cloaked; if (DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0) return true;
        uint pid; GetWindowThreadProcessId(h, out pid); if (pid == me) return true;
        StringBuilder sb = new StringBuilder(64); GetClassName(h, sb, 64);
        if (Array.IndexOf(shell, sb.ToString()) >= 0) return true;
        if (!string.Equals(MonDevice(h), device, StringComparison.OrdinalIgnoreCase)) return true;
        list.Add(h);
      } catch {}
      return true;
    };
    EnumWindows(cb, IntPtr.Zero);
    GC.KeepAlive(cb);
    foreach (IntPtr h in list) ShowWindowAsync(h, 7);   // SW_SHOWMINNOACTIVE: like Win+D, nothing else gets focus
    return list.ToArray();
  }
  // Bottom of the stack first so the order comes back the same, then give focus back to the one that was on top (often the game)
  public static int Restore(IntPtr[] list) {
    if (list == null) return 0;
    int n = 0;
    for (int i = list.Length - 1; i >= 0; i--) {
      if (IsWindow(list[i]) && IsIconic(list[i])) { ShowWindowAsync(list[i], 9); n++; }
    }
    if (list.Length > 0 && IsWindow(list[0])) { Thread.Sleep(150); SetForegroundWindow(list[0]); }
    return n;
  }
}
// Keeps chosen windows out of Win+Tab / Alt+Tab by giving them the tool-window style; the original style is put back when they stop matching
public static class TabHide {
  delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int idx);
  [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int idx, int v);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint f);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int n);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  static Dictionary<IntPtr, int> orig = new Dictionary<IntPtr, int>();
  static Dictionary<uint, string> pnames = new Dictionary<uint, string>();
  public static string Log = "";
  public static bool IsHidden(IntPtr h) { lock (orig) { return orig.ContainsKey(h); } }
  static string Proc(uint pid) {
    string n; if (pnames.TryGetValue(pid, out n)) return n;
    try { n = System.Diagnostics.Process.GetProcessById((int)pid).ProcessName; } catch { n = ""; }
    pnames[pid] = n; return n;
  }
  static void Style(IntPtr h, int ex) { SetWindowLong(h, -20, ex); SetWindowPos(h, IntPtr.Zero, 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0004 | 0x0010 | 0x0020); }
  public static void Apply(string[] rules, IntPtr self, bool hideSelf) {
    Log = "";
    uint me = (uint)System.Diagnostics.Process.GetCurrentProcess().Id;
    List<IntPtr> seen = new List<IntPtr>();
    EnumProc cb = delegate(IntPtr h, IntPtr l) {
      try {
        if (!IsWindowVisible(h) || GetWindow(h, 4) != IntPtr.Zero) return true;
        uint pid; GetWindowThreadProcessId(h, out pid);
        bool want;
        if (pid == me) want = hideSelf && h == self;
        else {
          StringBuilder sb = new StringBuilder(256); GetWindowText(h, sb, 256);
          string title = sb.ToString(); if (title.Length == 0) return true;
          string pn = Proc(pid);
          want = false;
          foreach (string r in rules) {
            if (r.Length == 0) continue;
            if (string.Equals(pn, r, StringComparison.OrdinalIgnoreCase) || title.IndexOf(r, StringComparison.OrdinalIgnoreCase) >= 0) { want = true; break; }
          }
        }
        seen.Add(h);
        lock (orig) {
          if (want && !orig.ContainsKey(h)) {
            int ex = GetWindowLong(h, -20); orig[h] = ex;
            Style(h, (ex | 0x80) & ~0x40000);
            Log += "hid " + Proc(pid) + "; ";
          } else if (!want && orig.ContainsKey(h)) {
            Style(h, orig[h]); orig.Remove(h);
            Log += "unhid " + Proc(pid) + "; ";
          }
        }
      } catch {}
      return true;
    };
    EnumWindows(cb, IntPtr.Zero);
    GC.KeepAlive(cb);
    lock (orig) {
      List<IntPtr> gone = new List<IntPtr>();
      foreach (IntPtr h in orig.Keys) if (!IsWindow(h)) gone.Add(h);
      foreach (IntPtr h in gone) orig.Remove(h);
    }
  }
}
"@

# Master volume of the default playback device (Windows Core Audio)
Add-Type @"
using System;
using System.Runtime.InteropServices;
[ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioEndpointVolumeCS {
  int RegisterControlChangeNotify(IntPtr p); int UnregisterControlChangeNotify(IntPtr p);
  int GetChannelCount(out int c);
  int SetMasterVolumeLevel(float l, ref Guid g); int SetMasterVolumeLevelScalar(float l, ref Guid g);
  int GetMasterVolumeLevel(out float l); int GetMasterVolumeLevelScalar(out float l);
  int SetChannelVolumeLevel(uint n, float l, ref Guid g); int SetChannelVolumeLevelScalar(uint n, float l, ref Guid g);
  int GetChannelVolumeLevel(uint n, out float l); int GetChannelVolumeLevelScalar(uint n, out float l);
  int SetMute([MarshalAs(UnmanagedType.Bool)] bool m, ref Guid g); int GetMute([MarshalAs(UnmanagedType.Bool)] out bool m);
}
[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceCS { int Activate(ref Guid id, int ctx, IntPtr p, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumeratorCS { int EnumAudioEndpoints(int flow, int mask, out IntPtr d); int GetDefaultAudioEndpoint(int flow, int role, out IMMDeviceCS d); }
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class MMDeviceEnumeratorCS {}
public static class Vol {
  static IAudioEndpointVolumeCS Ep() {
    IMMDeviceEnumeratorCS en = (IMMDeviceEnumeratorCS)(new MMDeviceEnumeratorCS());
    IMMDeviceCS dev; Marshal.ThrowExceptionForHR(en.GetDefaultAudioEndpoint(0, 1, out dev));
    Guid iid = typeof(IAudioEndpointVolumeCS).GUID; object o;
    Marshal.ThrowExceptionForHR(dev.Activate(ref iid, 23, IntPtr.Zero, out o));
    return (IAudioEndpointVolumeCS)o;
  }
  // -1 when there is no playback device
  public static int Get() { try { float l; Ep().GetMasterVolumeLevelScalar(out l); return (int)Math.Round(l * 100); } catch { return -1; } }
  public static void Set(int pct) { try { Guid g = Guid.Empty; Ep().SetMasterVolumeLevelScalar(Math.Max(0, Math.Min(100, pct)) / 100f, ref g); } catch {} }
  public static bool Muted { get { try { bool m; Ep().GetMute(out m); return m; } catch { return false; } } }
  public static void Mute(bool m) { try { Guid g = Guid.Empty; Ep().SetMute(m, ref g); } catch {} }
}
[ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionManager2CS {
  int GetAudioSessionControl(IntPtr g, int f, out IntPtr c); int GetSimpleAudioVolume(IntPtr g, int f, out IntPtr v);
  int GetSessionEnumerator(out IAudioSessionEnumeratorCS e);
}
[ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionEnumeratorCS { int GetCount(out int n); int GetSession(int i, out IAudioSessionControl2CS s); }
[ComImport, Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioSessionControl2CS {
  int GetState(out int st); int GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string n); int SetDisplayName([MarshalAs(UnmanagedType.LPWStr)] string n, ref Guid g);
  int GetIconPath([MarshalAs(UnmanagedType.LPWStr)] out string p); int SetIconPath([MarshalAs(UnmanagedType.LPWStr)] string p, ref Guid g);
  int GetGroupingParam(out Guid g); int SetGroupingParam(ref Guid g, ref Guid c);
  int RegisterAudioSessionNotification(IntPtr n); int UnregisterAudioSessionNotification(IntPtr n);
  int GetSessionIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string s); int GetSessionInstanceIdentifier([MarshalAs(UnmanagedType.LPWStr)] out string s);
  int GetProcessId(out uint pid); [PreserveSig] int IsSystemSoundsSession();
}
[ComImport, Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ISimpleAudioVolumeCS {
  int SetMasterVolume(float l, ref Guid g); int GetMasterVolume(out float l);
  int SetMute([MarshalAs(UnmanagedType.Bool)] bool m, ref Guid g); int GetMute([MarshalAs(UnmanagedType.Bool)] out bool m);
}
public class MixApp { public string Name = ""; public int Vol = -1; public bool Muted; }
// Per-app volume (like the Windows volume mixer). Sessions of the same app are grouped by name and move together.
public static class Mixer {
  public static string Diag = "";
  // Session volume objects only answer on a multithreaded (MTA) thread; the app's UI thread is STA
  static void Mta(System.Threading.ThreadStart f) {
    System.Threading.Thread t = new System.Threading.Thread(f);
    t.SetApartmentState(System.Threading.ApartmentState.MTA); t.IsBackground = true;
    t.Start(); t.Join(4000);
  }
  static System.Collections.Generic.Dictionary<uint, string> names = new System.Collections.Generic.Dictionary<uint, string>();
  static string AppName(uint pid) {
    string n;
    if (names.TryGetValue(pid, out n)) return n;
    n = "App " + pid;
    try {
      System.Diagnostics.Process p = System.Diagnostics.Process.GetProcessById((int)pid);
      n = p.ProcessName;
      try { string d = p.MainModule.FileVersionInfo.FileDescription; if (!string.IsNullOrEmpty(d) && d.Length <= 40) n = d.Trim(); } catch {}
    } catch {}
    names[pid] = n; return n;
  }
  delegate void Each(string name, ISimpleAudioVolumeCS v);
  static void ForEach(Each cb) {
    IMMDeviceEnumeratorCS en = (IMMDeviceEnumeratorCS)(new MMDeviceEnumeratorCS());
    IMMDeviceCS dev; Marshal.ThrowExceptionForHR(en.GetDefaultAudioEndpoint(0, 1, out dev));
    Guid iid = typeof(IAudioSessionManager2CS).GUID; object o;
    Marshal.ThrowExceptionForHR(dev.Activate(ref iid, 23, IntPtr.Zero, out o));
    IAudioSessionEnumeratorCS se; ((IAudioSessionManager2CS)o).GetSessionEnumerator(out se);
    int n; se.GetCount(out n);
    Diag = "sessions " + n;
    for (int i = 0; i < n; i++) {
      try {
        IAudioSessionControl2CS c; se.GetSession(i, out c);
        int st; c.GetState(out st); if (st == 2) continue;   // expired
        string name;
        if (c.IsSystemSoundsSession() == 0) name = "System sounds";
        else { uint pid; c.GetProcessId(out pid); if (pid == 0) continue; name = AppName(pid); }
        cb(name, (ISimpleAudioVolumeCS)c);
      } catch (Exception ex) { Diag += "; session " + i + ": " + ex.GetType().Name + " " + ex.Message; }
    }
  }
  public static MixApp[] List() {
    System.Collections.Generic.List<MixApp> list = new System.Collections.Generic.List<MixApp>();
    Mta(delegate() { ListInto(list); });
    lock (list) { return list.ToArray(); }
  }
  static void ListInto(System.Collections.Generic.List<MixApp> list) {
    lock (list) {
    try {
      ForEach(delegate(string name, ISimpleAudioVolumeCS v) {
        foreach (MixApp a in list) if (a.Name == name) return;
        MixApp m = new MixApp(); m.Name = name;
        float l = -1; try { v.GetMasterVolume(out l); } catch {} if (l >= 0) m.Vol = (int)Math.Round(l * 100);
        bool mu = false; try { v.GetMute(out mu); } catch {} m.Muted = mu;
        list.Add(m);
      });
    } catch (Exception ex) { Diag += "; list: " + ex.GetType().Name + " " + ex.Message; }
    list.Sort(delegate(MixApp a, MixApp b) { return string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase); });
    }
  }
  public static void Set(string name, int pct) {
    float l = Math.Max(0, Math.Min(100, pct)) / 100f;
    Mta(delegate() { try { ForEach(delegate(string n, ISimpleAudioVolumeCS v) { if (n == name) { Guid g = Guid.Empty; v.SetMasterVolume(l, ref g); } }); } catch {} });
  }
  public static void Mute(string name, bool m) {
    Mta(delegate() { try { ForEach(delegate(string n, ISimpleAudioVolumeCS v) { if (n == name) { Guid g = Guid.Empty; v.SetMute(m, ref g); } }); } catch {} });
  }
}
"@

$AppId = 'Ethan.SleepTimer'
[void][Pwr]::SetCurrentProcessExplicitAppUserModelID($AppId)

# --- Only one copy running at a time (a second launch just opens the running one) ---
$created = $false
$script:mutex = New-Object System.Threading.Mutex($true, 'Local\SleepTimerApp', [ref]$created)
$script:showEvt = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'Local\SleepTimerShow')
if (-not $created) {
  if (-not $Tray) { [void]$script:showEvt.Set() }
  return
}

$inv = [System.Globalization.CultureInfo]::InvariantCulture

# --- Log ---
$script:logPath = Join-Path $PSScriptRoot 'error.log'
function Write-Log([string]$msg) {
  try { Add-Content -LiteralPath $script:logPath -Value "[$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')] $msg" } catch {}
}
function Write-ErrLog {
  if ($Error.Count -eq 0) { return }
  foreach ($e in @($Error)) { Write-Log ("ERROR " + $e.ToString() + ' | ' + ($e.InvocationInfo.PositionMessage -replace '\s+', ' ')) }
  $Error.Clear()
}
trap { Write-ErrLog; continue }
if ((Test-Path -LiteralPath $script:logPath) -and (Get-Item -LiteralPath $script:logPath).Length -gt 200KB) { Remove-Item -LiteralPath $script:logPath }
Write-Log "started (tray=$Tray)"

# =================== Settings ===================
$cfgDir  = Join-Path $env:APPDATA 'SleepTimer'
$cfgPath = Join-Path $cfgDir 'settings.json'
$cfg = [ordered]@{
  OffOn = $false; OffAt = '22:30'
  OnOn  = $false; OnAt  = '07:00'
  ScreenH = 0; ScreenM = 5
  SleepH  = 2; SleepM  = 0
  LightsOn = $true
  LightColor = 'FF1C00'
  OpenRgbPath = (Join-Path $env:ProgramFiles 'OpenRGB\OpenRGB.exe')
  Presets = @(
    [ordered]@{ Name = 'Dark orange'; Hex = 'FF1C00' },
    [ordered]@{ Name = 'Deep purple'; Hex = '6000FF' },
    [ordered]@{ Name = 'White';       Hex = 'FFFFFF' }
  )
  PresetsVersion = 2
  Routines = @(
    [ordered]@{ Name = 'Bedtime'; Screen = 'now'; ScreenMin = 15; Sleep = 'in'; SleepMin = 60; Lights = 'none'; LightsHex = 'FF1C00'; Bright = 'none'; BrightPct = 30; Ring = 'none' }
  )
  PendingOff = ''
  PendingSleep = ''
  WinW = 1392; WinH = 1064
  HideSelf = $true
  HideList = ''
  LayoutVersion = 0
  # Monitor library: what each monitor model can do. Match = comma-separated bits of its name or model code.
  # Off = 'power' (DDC/CI power off) or 'cover' (black full-screen cover, for monitors that ignore DDC power)
  Library = @(
    [ordered]@{ Name = 'Samsung Odyssey OLED G6 (G60SD)'; Match = 'G60SD'; Ring = $true; Off = 'cover' },
    [ordered]@{ Name = 'HP 324pv'; Match = '324pv'; Ring = $false; Off = 'power' }
  )
  # Customize: items turned on or off by hand (anything not listed uses its default)
  Show = [ordered]@{}
  AutoUpdate = $true
}
if (Test-Path $cfgPath) {
  try {
    $j = Get-Content $cfgPath -Raw | ConvertFrom-Json
    $keepPresets = ($j.PresetsVersion -ge 2)
    foreach ($k in @($cfg.Keys)) {
      if ($k -in @('Presets', 'PresetsVersion') -and -not $keepPresets) { continue }
      if ($null -ne $j.$k) { $cfg[$k] = $j.$k }
    }
  } catch {}
}
# Layout 3: Brightness row on Home, window kept at 4:3 (never taller than wide). Grow older saved windows to fit.
if ([int]$cfg.LayoutVersion -lt 3) { $cfg.WinW = [math]::Max([int]$cfg.WinW, 1216); $cfg.WinH = [math]::Max([int]$cfg.WinH, 912); $cfg.LayoutVersion = 3 }
# Layout 4: light ring row on top of Home (+96 px). Still never taller than wide.
if ([int]$cfg.LayoutVersion -lt 4) { $cfg.WinW = [math]::Max([int]$cfg.WinW, 1312); $cfg.WinH = [math]::Max([int]$cfg.WinH, 1008); $cfg.LayoutVersion = 4 }
# Layout 5: "All screens" master row on top of the Screens card (+56 px)
if ([int]$cfg.LayoutVersion -lt 5) { $cfg.WinW = [math]::Max([int]$cfg.WinW, 1392); $cfg.WinH = [math]::Max([int]$cfg.WinH, 1064); $cfg.LayoutVersion = 5 }
$script:loading = $true
function Save-Settings {
  if ($script:loading) { return }
  try {
    New-Item -ItemType Directory -Force -Path $cfgDir | Out-Null
    $cfg | ConvertTo-Json -Depth 6 | Set-Content -Path $cfgPath
  } catch {}
}

$script:presets = New-Object System.Collections.ArrayList
foreach ($p in @($cfg.Presets)) { if ($p -and $p.Hex) { [void]$script:presets.Add(@{ Name = [string]$p.Name; Hex = [string]$p.Hex }) } }
function Save-Presets { $cfg.Presets = @($script:presets | ForEach-Object { [ordered]@{ Name = $_.Name; Hex = $_.Hex } }); Save-Settings }

$script:routines = New-Object System.Collections.ArrayList
foreach ($r in @($cfg.Routines)) {
  if ($r -and $r.Name) {
    [void]$script:routines.Add(@{
      Name = [string]$r.Name; Screen = [string]$r.Screen; ScreenMin = [int]$r.ScreenMin
      Sleep = [string]$r.Sleep; SleepMin = [int]$r.SleepMin; Lights = [string]$r.Lights; LightsHex = [string]$r.LightsHex
      Bright = $(if ($r.Bright) { [string]$r.Bright } else { 'none' }); BrightPct = $(if ($null -ne $r.BrightPct) { [int]$r.BrightPct } else { 50 })
      Ring = $(if ($r.Ring -in @('on', 'off')) { [string]$r.Ring } else { 'none' })
    })
  }
}
$script:library = New-Object System.Collections.ArrayList
foreach ($e in @($cfg.Library)) {
  if ($e -and $e.Name) { [void]$script:library.Add(@{ Name = [string]$e.Name; Match = [string]$e.Match; Ring = [bool]$e.Ring; Off = $(if ($e.Off -eq 'cover') { 'cover' } else { 'power' }) }) }
}
function Save-Library {
  $cfg.Library = @($script:library | ForEach-Object { [ordered]@{ Name = $_.Name; Match = $_.Match; Ring = [bool]$_.Ring; Off = $_.Off } })
  Save-Settings
}
$script:show = @{}
if ($cfg.Show -is [System.Collections.IDictionary]) { foreach ($k in @($cfg.Show.Keys)) { $script:show[[string]$k] = [bool]$cfg.Show[$k] } }
elseif ($cfg.Show) { foreach ($pp in $cfg.Show.PSObject.Properties) { $script:show[$pp.Name] = [bool]$pp.Value } }

function Save-Routines {
  $cfg.Routines = @($script:routines | ForEach-Object { [ordered]@{ Name = $_.Name; Screen = $_.Screen; ScreenMin = $_.ScreenMin; Sleep = $_.Sleep; SleepMin = $_.SleepMin; Lights = $_.Lights; LightsHex = $_.LightsHex; Bright = $_.Bright; BrightPct = $_.BrightPct; Ring = $_.Ring } })
  Save-Settings
}

function Read-Pending([string]$s) {
  if (-not $s) { return $null }
  try { $d = [datetime]::Parse($s, $inv, [System.Globalization.DateTimeStyles]::RoundtripKind) } catch { return $null }
  if ($d -le (Get-Date)) { return $null }
  return $d
}
$script:pendingOff   = Read-Pending $cfg.PendingOff
$script:pendingSleep = Read-Pending $cfg.PendingSleep

$script:fired = @{ Off = ''; On = '' }
$script:myStamp = (Get-Item -LiteralPath $PSCommandPath).LastWriteTimeUtc
$script:lightsAutoOff = $false
$script:lightsAreOff  = $false
$script:offTick = [uint32]0

$icoPath  = Join-Path $PSScriptRoot 'ControlStation.ico'
if (-not (Test-Path $icoPath)) { $icoPath = Join-Path $PSScriptRoot 'SleepTimer.ico' }
$logoPath = Join-Path $PSScriptRoot 'logo-cs.png'
if (-not (Test-Path $logoPath)) { $logoPath = Join-Path $PSScriptRoot 'logo.png' }

# =================== Shortcuts (same icon + taskbar button everywhere) ===================
$AppName = 'Control Station'
$startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) "$AppName.lnk"
$oldStartupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Sleep Timer.lnk'
function Set-Shortcut([string]$path, [string]$extra) {
  $sh = New-Object -ComObject WScript.Shell
  $l = $sh.CreateShortcut($path)
  $l.TargetPath = Join-Path $env:SystemRoot 'System32\conhost.exe'
  $l.Arguments = '--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '"' + $extra
  $l.WorkingDirectory = $PSScriptRoot
  if (Test-Path $icoPath) { $l.IconLocation = "$icoPath,0" }
  $l.WindowStyle = 7
  $l.Description = $AppName
  $l.Save()
  try { [LinkId]::Set($path, $AppId) } catch { Write-Log "shortcut id: $($_.Exception.Message)" }
}
function Update-Shortcuts {
  # Rename old "Sleep Timer" Start menu / Desktop / Startup shortcuts to the new name
  foreach ($dir in @([Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop'))) {
    $old = Join-Path $dir 'Sleep Timer.lnk'
    $new = Join-Path $dir "$AppName.lnk"
    if (Test-Path -LiteralPath $old) { Set-Shortcut $new ''; Remove-Item -LiteralPath $old -Force }
    elseif (Test-Path -LiteralPath $new) { Set-Shortcut $new '' }
  }
  if (Test-Path -LiteralPath $oldStartupLnk) { Set-Shortcut $startupLnk ' -Tray'; Remove-Item -LiteralPath $oldStartupLnk -Force }
  elseif (Test-Path -LiteralPath $startupLnk) { Set-Shortcut $startupLnk ' -Tray' }
  # Pinned taskbar item: keep its file name (renaming it would unpin it), just refresh icon and app ID
  $pinDir = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
  foreach ($nm in @('Sleep Timer.lnk', "$AppName.lnk")) {
    $pth = Join-Path $pinDir $nm
    if (Test-Path -LiteralPath $pth) { Set-Shortcut $pth '' }
  }
}
function Set-Startup($on) {
  if ($on) { Set-Shortcut $startupLnk ' -Tray' }
  elseif (Test-Path $startupLnk) { Remove-Item $startupLnk -Force }
}
try { Update-Shortcuts } catch {}

# =================== Lights (OpenRGB) ===================
function Invoke-OpenRGB([string]$hex) {
  if (-not $cfg.LightsOn) { return }
  $exe = $cfg.OpenRgbPath
  if (-not (Test-Path $exe)) { Write-Log "OpenRGB.exe not found at $exe"; return }
  try {
    if ($script:rgbProc -and -not $script:rgbProc.HasExited) { try { $script:rgbProc.Kill() } catch {} }
    $out = Join-Path $PSScriptRoot 'openrgb_last.log'
    $err = Join-Path $PSScriptRoot 'openrgb_last_err.log'
    $script:rgbStart = Get-Date
    $script:rgbProc = Start-Process -FilePath $exe -ArgumentList "--mode static --color $hex" -WindowStyle Hidden -PassThru `
      -RedirectStandardOutput $out -RedirectStandardError $err
    Write-Log "lights -> $hex"
  } catch {}
}
# OpenRGB lights only when this PC has OpenRGB (and lights are turned on in Settings)
function Test-Rgb { return [bool]($cfg.LightsOn -and $cfg.OpenRgbPath -and (Test-Path -LiteralPath ([string]$cfg.OpenRgbPath))) }
$script:hasRgb = Test-Rgb
function Set-LightsOff([switch]$Auto) {
  if (-not $script:hasRgb) { return }
  Invoke-OpenRGB '000000'
  $script:lightsAreOff = $true
  $script:lightsAutoOff = [bool]$Auto
  $script:offTick = [Pwr]::Now()
  Update-LightsStatus
}
function Set-LightsOn {
  if (-not $script:hasRgb) { return }
  $script:lightsAreOff = $false
  $script:lightsAutoOff = $false
  Invoke-OpenRGB $cfg.LightColor
  Update-LightsStatus
}

# =================== Screen and sleep ===================
function Test-Due($at, $key) {
  $today = (Get-Date).ToString('yyyy-MM-dd')
  if ($script:fired[$key] -eq $today) { return $false }
  $t = [datetime]::ParseExact($at, 'HH:mm', $inv)
  $now = Get-Date
  if ($now -ge $t -and $now -lt $t.AddMinutes(2)) { $script:fired[$key] = $today; return $true }
  return $false
}
function Invoke-ScreenOff { Set-LightsOff -Auto; [Pwr]::ScreenOff(); $script:offTick = [Pwr]::Now() }
function Invoke-ScreenOn { [Pwr]::ScreenOn(); Set-LightsOn }
function Invoke-SleepNow {
  Set-LightsOff -Auto
  Start-Sleep -Milliseconds 1500
  [System.Windows.Forms.Application]::SetSuspendState([System.Windows.Forms.PowerState]::Suspend, $false, $false) | Out-Null
}
function Save-Pending {
  $cfg.PendingOff   = if ($script:pendingOff)   { $script:pendingOff.ToString('o') }   else { '' }
  $cfg.PendingSleep = if ($script:pendingSleep) { $script:pendingSleep.ToString('o') } else { '' }
  Save-Settings
}

# =================== Colors / helpers ===================
function ConvertTo-Color([string]$hex) {
  try { return [System.Drawing.ColorTranslator]::FromHtml('#' + $hex.TrimStart('#')) } catch { return [System.Drawing.Color]::White }
}
function Get-TextColor($c) {
  if (($c.R * 0.299 + $c.G * 0.587 + $c.B * 0.114) -lt 150) { return [System.Drawing.Color]::White }
  return [System.Drawing.Color]::FromArgb(20, 20, 24)
}
function Get-Luma([string]$hex) { $c = ConvertTo-Color $hex; return $c.R * 0.299 + $c.G * 0.587 + $c.B * 0.114 }
function ConvertTo-Hsv($c) {
  $r = $c.R / 255.0; $g = $c.G / 255.0; $b = $c.B / 255.0
  $max = [math]::Max($r, [math]::Max($g, $b)); $min = [math]::Min($r, [math]::Min($g, $b)); $d = $max - $min
  $h = 0.0
  if ($d -gt 0) {
    if ($max -eq $r) { $h = 60 * ((($g - $b) / $d) % 6) }
    elseif ($max -eq $g) { $h = 60 * ((($b - $r) / $d) + 2) }
    else { $h = 60 * ((($r - $g) / $d) + 4) }
  }
  if ($h -lt 0) { $h += 360 }
  $s = if ($max -gt 0) { $d / $max } else { 0 }
  return @($h, $s, $max)
}
function ConvertFrom-Hsv([double]$h, [double]$s, [double]$v) {
  $h = (($h % 360) + 360) % 360
  $c = $v * $s; $x = $c * (1 - [math]::Abs((($h / 60) % 2) - 1)); $m = $v - $c
  switch ([int][math]::Floor($h / 60)) {
    0 { $r = $c; $g = $x; $b = 0 } 1 { $r = $x; $g = $c; $b = 0 } 2 { $r = 0; $g = $c; $b = $x }
    3 { $r = 0; $g = $x; $b = $c } 4 { $r = $x; $g = 0; $b = $c } default { $r = $c; $g = 0; $b = $x }
  }
  return '{0:X2}{1:X2}{2:X2}' -f [int][math]::Round(($r + $m) * 255), [int][math]::Round(($g + $m) * 255), [int][math]::Round(($b + $m) * 255)
}
function Get-Shades([string]$hex) {
  $hsv = ConvertTo-Hsv (ConvertTo-Color $hex)
  if ($hsv[1] -lt 0.2) {
    return @(@('FFFFFF','FFF5EA','FFEBD6','FFE0C0','FFD4A8','FFC890','F2F5FF','E4ECFF','D6E2FF','C8D8FF') | Sort-Object { Get-Luma $_ } -Descending)
  }
  $list = @(foreach ($off in @(-16, -12, -8, -4, 0, 4, 8, 12, 16, 20)) { ConvertFrom-Hsv ($hsv[0] + $off) $hsv[1] 1.0 })
  if ((Get-Luma $list[0]) -lt (Get-Luma $list[-1])) { [array]::Reverse($list) }
  return $list
}

# Theme
function C([string]$h) { return [System.Drawing.ColorTranslator]::FromHtml($h) }
$TH = @{
  Bg = C '#111216'; Nav = C '#16171C'; Card = C '#1D1F26'; Field = C '#292C35'; Hover = C '#343844'; Pressed = C '#3D4250'
  Text = C '#ECECEF'; Muted = C '#9A9DA8'; Dim = C '#6B6F7B'; Accent = C '#FF6A1A'; AccentHover = C '#FF8240'
  Accent2 = C '#8B5CF6'; Line = C '#2C2F38'; Danger = C '#E5484D'; Dark = C '#16161A'
}
$F = @{
  Base  = New-Object System.Drawing.Font('Segoe UI', 10)
  Small = New-Object System.Drawing.Font('Segoe UI', 9)
  Bold  = New-Object System.Drawing.Font('Segoe UI Semibold', 10.5)
  Title = New-Object System.Drawing.Font('Segoe UI Semibold', 13)
  Big   = New-Object System.Drawing.Font('Segoe UI Light', 34)
  Nav   = New-Object System.Drawing.Font('Segoe UI Semibold', 11)
  Brand = New-Object System.Drawing.Font('Segoe UI Semibold', 15)
}

function New-Label([string]$text, $font, $color) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.AutoSize = $true; $l.BackColor = [System.Drawing.Color]::Transparent
  $l.Font = if ($font) { $font } else { $F.Base }
  $l.ForeColor = if ($color) { $color } else { $TH.Text }
  return $l
}
function New-Button([string]$text, [string]$kind, $action) {
  $b = New-Object RoundButton
  $b.Text = $text; $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.Cursor = 'Hand'
  $b.Font = $F.Bold; $b.TabStop = $false; $b.Radius = 12
  Set-ButtonKind $b $kind
  if ($action) { $b.add_Click($action) }
  return $b
}
function Set-ButtonKind($b, [string]$kind) {
  switch ($kind) {
    'accent' { $b.BackColor = $TH.Accent; $b.ForeColor = $TH.Dark; $b.FlatAppearance.MouseOverBackColor = $TH.AccentHover; $b.FlatAppearance.MouseDownBackColor = $TH.Accent }
    'ghost'  { $b.BackColor = $TH.Card; $b.ForeColor = $TH.Muted; $b.FlatAppearance.MouseOverBackColor = $TH.Field; $b.FlatAppearance.MouseDownBackColor = $TH.Hover }
    'danger' { $b.BackColor = $TH.Field; $b.ForeColor = $TH.Danger; $b.FlatAppearance.MouseOverBackColor = $TH.Hover; $b.FlatAppearance.MouseDownBackColor = $TH.Pressed }
    default  { $b.BackColor = $TH.Field; $b.ForeColor = $TH.Text; $b.FlatAppearance.MouseOverBackColor = $TH.Hover; $b.FlatAppearance.MouseDownBackColor = $TH.Pressed }
  }
}
function Place($parent, $ctl, $x, $y, $w, $h) {
  $ctl.Location = New-Object System.Drawing.Point($x, $y)
  if ($w) { $ctl.Width = $w }
  if ($h) { $ctl.Height = $h }
  $parent.Controls.Add($ctl)
  return $ctl
}
function New-Card {
  $c = New-Object RoundPanel
  $c.Radius = 20
  $c.BackColor = $TH.Card; $c.Dock = 'Fill'; $c.Margin = New-Object System.Windows.Forms.Padding(8)
  return $c
}
function New-RoundText([int]$w) {
  $wrap = New-Object RoundPanel
  $wrap.Radius = 10; $wrap.BackColor = $TH.Field
  $wrap.Size = New-Object System.Drawing.Size($w, 38)
  $wrap.Padding = New-Object System.Windows.Forms.Padding(12, 9, 12, 0)
  $tb = New-Object System.Windows.Forms.TextBox
  $tb.BorderStyle = 'None'; $tb.BackColor = $TH.Field; $tb.ForeColor = $TH.Text; $tb.Font = $F.Bold; $tb.Dock = 'Fill'
  $wrap.Controls.Add($tb)
  $wrap.Tag = $tb
  $wrap.add_Click({ param($s, $e) $s.Tag.Focus() })
  return $wrap
}

# Stepper: [-] value [+]  (custom so it stays dark)
function New-Stepper([int]$min, [int]$max, [int]$val, [int]$step, [scriptblock]$fmt, [scriptblock]$onChange, [int]$w) {
  $p = New-Object RoundPanel
  $p.Radius = 12; $p.Padding = New-Object System.Windows.Forms.Padding(3)
  $p.Size = New-Object System.Drawing.Size(([math]::Max($w, 100)), 40); $p.BackColor = $TH.Field
  $lbl = New-Object System.Windows.Forms.Label
  $lbl.Dock = 'Fill'; $lbl.TextAlign = 'MiddleCenter'; $lbl.Font = $F.Bold; $lbl.ForeColor = $TH.Text; $lbl.BackColor = [System.Drawing.Color]::Transparent
  $minus = New-Button ([string][char]0x2212) 'field' { param($s, $e) Step-Stepper $s.Parent (-1) }
  $minus.Dock = 'Left'; $minus.Width = 34; $minus.Radius = 9
  $plus = New-Button '+' 'field' { param($s, $e) Step-Stepper $s.Parent 1 }
  $plus.Dock = 'Right'; $plus.Width = 34; $plus.Radius = 9
  $p.Controls.Add($lbl); $p.Controls.Add($minus); $p.Controls.Add($plus)
  $p.Tag = @{ Min = $min; Max = $max; Step = $step; Value = $val; Fmt = $fmt; OnChange = $onChange; Lbl = $lbl }
  $lbl.add_MouseWheel({ param($s, $e) Step-Stepper $s.Parent ([math]::Sign($e.Delta)) })
  Update-Stepper $p
  return $p
}
function Update-Stepper($p) { $st = $p.Tag; $st.Lbl.Text = if ($st.Fmt) { & $st.Fmt $st.Value } else { [string]$st.Value } }
function Step-Stepper($p, [int]$dir) {
  $st = $p.Tag
  $v = $st.Value + $dir * $st.Step
  if ($v -gt $st.Max) { $v = $st.Min } elseif ($v -lt $st.Min) { $v = $st.Max }
  $st.Value = $v
  Update-Stepper $p
  if ($st.OnChange) { & $st.OnChange }
}
function Set-StepperValue($p, [int]$v) { $p.Tag.Value = $v; Update-Stepper $p }

# Segmented choice: [ A | B | C ]
function New-Segment($options, [string]$selected, [scriptblock]$onChange, [int]$w) {
  $p = New-Object RoundTable
  $p.Radius = 12
  $p.Size = New-Object System.Drawing.Size($w, 40); $p.BackColor = $TH.Field
  $p.ColumnCount = $options.Count; $p.RowCount = 1; $p.Padding = New-Object System.Windows.Forms.Padding(3)
  foreach ($o in $options) { [void]$p.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', (100 / $options.Count)))) }
  [void]$p.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
  $p.Tag = @{ Value = $selected; OnChange = $onChange; Buttons = @() }
  foreach ($o in $options) {
    $b = New-Button $o[1] 'field' { param($s, $e) Set-SegmentValue $s.Parent $s.Tag; $cb = $s.Parent.Tag.OnChange; if ($cb) { & $cb } }
    $b.Tag = $o[0]; $b.Dock = 'Fill'; $b.Margin = New-Object System.Windows.Forms.Padding(0); $b.Font = $F.Small; $b.Radius = 9
    $p.Controls.Add($b)
    $p.Tag.Buttons += $b
  }
  Set-SegmentValue $p $selected
  return $p
}
function Set-SegmentValue($p, [string]$v) {
  $p.Tag.Value = $v
  foreach ($b in $p.Tag.Buttons) {
    if ($b.Tag -eq $v) { $b.BackColor = $TH.Accent; $b.ForeColor = $TH.Dark; $b.FlatAppearance.MouseOverBackColor = $TH.AccentHover }
    else { $b.BackColor = $TH.Field; $b.ForeColor = $TH.Muted; $b.FlatAppearance.MouseOverBackColor = $TH.Hover }
  }
}

function Format-Left([datetime]$when) {
  $t = $when - (Get-Date)
  if ($t.TotalSeconds -lt 0) { $t = [timespan]::Zero }
  if ($t.TotalHours -ge 1) { return '{0}:{1:00}:{2:00}' -f [int][math]::Floor($t.TotalHours), $t.Minutes, $t.Seconds }
  return '{0}:{1:00}' -f $t.Minutes, $t.Seconds
}
function Format-Mins([int]$m) {
  if ($m -ge 60) { $hh = [int][math]::Floor($m / 60); $mm = $m % 60; if ($mm) { return "${hh}h ${mm}m" } else { return "${hh}h" } }
  return "${m}m"
}
function Format-Clock([int]$mins) { return ([datetime]::Today.AddMinutes($mins)).ToString('h:mm tt', $inv) }
function ConvertTo-ClockMins([string]$hhmm) { $t = [datetime]::ParseExact($hhmm, 'HH:mm', $inv); return $t.Hour * 60 + $t.Minute }

$tips = New-Object System.Windows.Forms.ToolTip

# =================== Window ===================
$form = New-Object System.Windows.Forms.Form
$form.Text = $AppName
$form.BackColor = $TH.Bg
$form.ForeColor = $TH.Text
$form.Font = $F.Base
$form.StartPosition = 'CenterScreen'
$form.MinimumSize = New-Object System.Drawing.Size(1056, 1016)
$form.ClientSize = New-Object System.Drawing.Size([int]$cfg.WinW, [int]$cfg.WinH)
$form.KeyPreview = $true
if (Test-Path $icoPath) { try { $form.Icon = New-Object System.Drawing.Icon($icoPath) } catch {} }
$form.add_HandleCreated({ param($s, $e) try { [Pwr]::DarkTitleBar($s.Handle) } catch {} })

# Header
$header = New-Object System.Windows.Forms.Panel
$header.Dock = 'Top'; $header.Height = 64; $header.BackColor = $TH.Nav
if (Test-Path $logoPath) {
  $pic = New-Object System.Windows.Forms.PictureBox
  $pic.Image = [System.Drawing.Image]::FromStream((New-Object System.IO.MemoryStream(, [System.IO.File]::ReadAllBytes($logoPath)))); $pic.SizeMode = 'Zoom'; $pic.BackColor = $TH.Nav
  [void](Place $header $pic 18 12 40 40)
}
[void](Place $header (New-Label $AppName $F.Brand $TH.Text) 66 17)
$btnFull = New-Button 'Full screen' 'ghost' { Switch-FullScreen }
$btnFull.BackColor = $TH.Nav
[void](Place $header $btnFull 700 14 130 36)
$lightsChip = New-Object RoundPanel
$lightsChip.Radius = 8
$lightsChip.Size = New-Object System.Drawing.Size(16, 16)
$lblLightsState = New-Label 'Lights' $F.Small $TH.Muted
$header.Controls.Add($lightsChip); $header.Controls.Add($lblLightsState)
function Update-HeaderLayout {
  $btnFull.Left = $header.Width - $btnFull.Width - 16
  $lblLightsState.Left = $btnFull.Left - $lblLightsState.Width - 18; $lblLightsState.Top = 24
  $lightsChip.Left = $lblLightsState.Left - 24; $lightsChip.Top = 24
}
$header.add_Resize({ Update-HeaderLayout })

# Nav rail
$nav = New-Object System.Windows.Forms.Panel
$nav.Dock = 'Left'; $nav.Width = 190; $nav.BackColor = $TH.Nav
$script:navButtons = @{}
$navY = 14
foreach ($n in @(@('home', 'Home'), @('displays', 'Displays'), @('lights', 'Lights'), @('routines', 'Routines'), @('settings', 'Settings'))) {
  $b = New-Button ('   ' + $n[1]) 'ghost' { param($s, $e) Show-Page $s.Tag }
  $b.Tag = $n[0]; $b.TextAlign = 'MiddleLeft'; $b.Font = $F.Nav; $b.BackColor = $TH.Nav; $b.Radius = 12
  [void](Place $nav $b 12 $navY 166 44)
  $script:navButtons[$n[0]] = $b
  $navY += 50
}
$lblHint = New-Label "F11   full screen`nEsc   exit full screen" $F.Small $TH.Dim
[void](Place $nav $lblHint 22 500)
$nav.add_Resize({ $lblHint.Top = $nav.Height - 56 })

# Content area
$content = New-Object System.Windows.Forms.Panel
$content.Dock = 'Fill'; $content.BackColor = $TH.Bg; $content.Padding = New-Object System.Windows.Forms.Padding(14)

$form.Controls.Add($content)
$form.Controls.Add($nav)
$form.Controls.Add($header)

$script:pages = @{}
function New-Page([string]$key) {
  $pg = New-Object System.Windows.Forms.Panel
  $pg.Dock = 'Fill'; $pg.BackColor = $TH.Bg; $pg.Visible = $false
  $content.Controls.Add($pg)
  $script:pages[$key] = $pg
  return $pg
}
function New-Grid($parent, [int]$cols, [int]$rows) {
  $g = New-Object System.Windows.Forms.TableLayoutPanel
  $g.Dock = 'Fill'; $g.BackColor = $TH.Bg; $g.ColumnCount = $cols; $g.RowCount = $rows
  for ($i = 0; $i -lt $cols; $i++) { [void]$g.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', (100 / $cols)))) }
  for ($i = 0; $i -lt $rows; $i++) { [void]$g.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', (100 / $rows)))) }
  $parent.Controls.Add($g)
  return $g
}
function Add-CardTitle($card, [string]$title, [string]$sub) {
  [void](Place $card (New-Label $title $F.Title $TH.Text) 22 18)
  if ($sub) { [void](Place $card (New-Label $sub $F.Small $TH.Muted) 23 45) }
}
function New-ColorTile([string]$hex, [string]$name, [int]$w, [int]$h, $onClick) {
  $b = New-Button '' 'field' $onClick
  $col = ConvertTo-Color $hex
  $b.BackColor = $col; $b.FlatAppearance.MouseOverBackColor = $col; $b.FlatAppearance.MouseDownBackColor = $col
  $b.FlatAppearance.BorderSize = 3; $b.FlatAppearance.BorderColor = $TH.Card; $b.Radius = 14
  $b.Size = New-Object System.Drawing.Size($w, $h); $b.Tag = $hex
  $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 8)
  if ($name) { $tips.SetToolTip($b, "$name  #$hex") }
  return $b
}

# ---------- HOME ----------
$pgHome = New-Page 'home'
$gridHome = New-Grid $pgHome 2 4
$gridHome.RowStyles[0].SizeType = 'Absolute'; $gridHome.RowStyles[0].Height = 192
$gridHome.RowStyles[1].SizeType = 'Absolute'; $gridHome.RowStyles[1].Height = 184
$gridHome.RowStyles[2].SizeType = 'Absolute'; $gridHome.RowStyles[2].Height = 146
$gridHome.RowStyles[3].Height = 100

# All screens: the master section with every-monitor actions (brightness for all, show desktop, screens off)
$cardHomeAll = New-Card
Add-CardTitle $cardHomeAll 'Master control' ''
$cardHomeAll.Controls[0].ForeColor = $TH.Accent
$btnBrightMax = Place $cardHomeAll (New-Button 'Max' 'accent' { Set-AllBrightness 100 }) 380 14 80 32
$btnBrightMin = Place $cardHomeAll (New-Button 'Min' 'field' { Set-AllBrightness 0 }) 290 14 80 32
$tips.SetToolTip($btnBrightMax, 'Every monitor to 100%')
$tips.SetToolTip($btnBrightMin, 'Every monitor to 0%')
$flowHomeAll = New-Object System.Windows.Forms.FlowLayoutPanel
$flowHomeAll.BackColor = $TH.Card; $flowHomeAll.FlowDirection = 'TopDown'; $flowHomeAll.WrapContents = $false
[void](Place $cardHomeAll $flowHomeAll 20 54 400 112)

# Master volume row (default playback device). Laid out like the brightness rows so the sliders line up.
$script:volTouched = [datetime]::MinValue
$script:volSync = $false
$script:volRow = New-Object RoundPanel
$script:volRow.Radius = 14; $script:volRow.BackColor = $TH.Field
$script:volRow.Size = New-Object System.Drawing.Size(400, 46)
$script:volRow.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
# "Volume" opens the per-app mixer under it
$script:mixOpen = $false
$btnVolT = New-Button ('Volume  ' + [char]0x25BE) 'ghost' { Switch-Mixer }
$btnVolT.BackColor = $TH.Field; $btnVolT.TextAlign = 'MiddleLeft'; $btnVolT.Radius = 10
$tips.SetToolTip($btnVolT, 'Show the volume of each app')
[void](Place $script:volRow $btnVolT 6 5 150 36)
$trkVol = New-Object FlatSlider
$trkVol.Minimum = 0; $trkVol.Maximum = 100; $trkVol.BackColor = $TH.Field
$trkVol.SmallChange = 2; $trkVol.LargeChange = 10
[void](Place $script:volRow $trkVol 210 6 300 30)
$lblVolV = Place $script:volRow (New-Label '--' $F.Title $TH.Text) 330 9
$btnMute = New-Button 'Mute' 'field' {
  $m = -not [Vol]::Muted
  [Vol]::Mute($m); $script:volTouched = Get-Date
  Update-VolumeView
  Write-Log "volume: $(if ($m) { 'muted' } else { 'unmuted' })"
}
$btnMute.Size = New-Object System.Drawing.Size(150, 36); $btnMute.Radius = 10
$script:volRow.Controls.Add($btnMute)
$trkVol.add_ValueChanged({
  if ($script:volSync) { return }
  $script:volTouched = Get-Date
  [Vol]::Set($trkVol.Value)
  $lblVolV.Text = "$($trkVol.Value)"
})
# Same keys as a brightness row so Update-BrightRowWidths sizes it; Pad lines its slider up with the ones that have two buttons
$script:rowPad = 158
$script:volRow.Tag = @{ Track = $trkVol; Val = $lblVolV; Compact = $true; Marks = @(); Power = $btnMute; Desk = $null; Pad = $script:rowPad }
function Update-VolumeView {
  $v = [Vol]::Get()
  $muted = [Vol]::Muted
  $script:volSync = $true
  if ($v -ge 0) { $trkVol.Enabled = $true; $trkVol.Value = $v; $lblVolV.Text = if ($muted) { 'Muted' } else { "$v" } }
  else { $trkVol.Enabled = $false; $lblVolV.Text = '--' }
  $script:volSync = $false
  $btnMute.Text = if ($muted) { 'Unmute' } else { 'Mute' }
  Set-ButtonKind $btnMute $(if ($muted) { 'accent' } else { 'field' })
}
$flowHomeAll.Controls.Add($script:volRow)

# Per-app mixer (hidden until Volume is pressed)
$pnlMixer = New-Object System.Windows.Forms.FlowLayoutPanel
$pnlMixer.BackColor = $TH.Card; $pnlMixer.FlowDirection = 'TopDown'; $pnlMixer.WrapContents = $false; $pnlMixer.AutoScroll = $true
$pnlMixer.Margin = New-Object System.Windows.Forms.Padding(0); $pnlMixer.Visible = $false; $pnlMixer.Size = New-Object System.Drawing.Size(400, 10)
$flowHomeAll.Controls.Add($pnlMixer)
$script:mixKeys = ''
$script:mixTouched = [datetime]::MinValue
$script:mixSync = $false
$script:mixRows = @()
$script:mixTick = 0
function New-MixRow($app) {
  $row = New-Object RoundPanel
  $row.Radius = 14; $row.BackColor = $TH.Field
  $row.Size = New-Object System.Drawing.Size(400, 46); $row.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
  $l = Place $row (New-Label $app.Name $F.Base $TH.Muted) 30 12
  $l.AutoSize = $false; $l.AutoEllipsis = $true; $l.Size = New-Object System.Drawing.Size(176, 24)
  $t = New-Object FlatSlider
  $t.Minimum = 0; $t.Maximum = 100; $t.BackColor = $TH.Field; $t.SmallChange = 2; $t.LargeChange = 10
  $t.Value = [math]::Max(0, $app.Vol); $t.Tag = $app.Name
  [void](Place $row $t 210 6 300 30)
  $v = Place $row (New-Label $(if ($app.Muted) { 'Muted' } else { "$($app.Vol)" }) $F.Title $TH.Text) 330 9
  $t.add_ValueChanged({
    param($snd, $e)
    if ($script:mixSync) { return }
    $script:mixTouched = Get-Date
    [Mixer]::Set([string]$snd.Tag, $snd.Value)
    foreach ($r in $script:mixRows) { if ($r.Track -eq $snd) { $r.Val.Text = "$($snd.Value)" } }
  })
  $mb = New-Button $(if ($app.Muted) { 'Unmute' } else { 'Mute' }) $(if ($app.Muted) { 'accent' } else { 'field' }) {
    param($snd, $e)
    $r = $snd.Tag
    $m = -not $r.Muted
    [Mixer]::Mute($r.Name, $m); $r.Muted = $m; $script:mixTouched = Get-Date
    $snd.Text = if ($m) { 'Unmute' } else { 'Mute' }; Set-ButtonKind $snd $(if ($m) { 'accent' } else { 'field' })
    $r.Val.Text = if ($m) { 'Muted' } else { "$($r.Track.Value)" }
  }
  $mb.Size = New-Object System.Drawing.Size(150, 36); $mb.Radius = 10
  $row.Controls.Add($mb)
  $row.Tag = @{ Track = $t; Val = $v; Compact = $true; Marks = @(); Power = $mb; Desk = $null; Pad = $script:rowPad; Name = $app.Name; Muted = [bool]$app.Muted }
  $mb.Tag = $row.Tag
  return $row
}
function Update-Mixer([switch]$Force) {
  if (-not $script:mixOpen) { return }
  $apps = @([Mixer]::List())
  $keys = ($apps | ForEach-Object { $_.Name }) -join '|'
  if ($Force -or $keys -ne $script:mixKeys) {
    Write-Log "mixer: $($apps.Count) app(s) [$keys] ($([Mixer]::Diag))"
    $script:mixKeys = $keys
    $pnlMixer.SuspendLayout(); $pnlMixer.Controls.Clear(); $script:mixRows = @()
    foreach ($a in $apps) { $r = New-MixRow $a; $pnlMixer.Controls.Add($r); $script:mixRows += $r.Tag }
    if ($apps.Count -eq 0) { $pnlMixer.Controls.Add((New-Label 'No apps are using sound right now' $F.Small $TH.Dim)) }
    $pnlMixer.ResumeLayout()
    $shown = [math]::Min([math]::Max($apps.Count, 1), 6)
    $pnlMixer.Height = $shown * 52
    Update-HomeLayout
    Update-BrightRowWidths
  } elseif (((Get-Date) - $script:mixTouched).TotalSeconds -gt 2) {
    $script:mixSync = $true
    foreach ($a in $apps) {
      foreach ($r in $script:mixRows) {
        if ($r.Name -eq $a.Name -and $a.Vol -ge 0) {
          $r.Track.Value = $a.Vol; $r.Muted = $a.Muted
          $r.Val.Text = if ($a.Muted) { 'Muted' } else { "$($a.Vol)" }
          $r.Power.Text = if ($a.Muted) { 'Unmute' } else { 'Mute' }; Set-ButtonKind $r.Power $(if ($a.Muted) { 'accent' } else { 'field' })
        }
      }
    }
    $script:mixSync = $false
  }
}
# Apps start unmuted: Windows sometimes remembers a mute (or 0 volume) for Chrome, Firefox, YouTube TV etc.
# For the first 10 s after an app shows up in the mixer, undo a mute or 0 volume. Apps already open when Control Station starts are left alone.
$script:seenApps = $null
$script:autoTick = 0
function Invoke-AutoUnmute {
  $apps = @([Mixer]::List())
  $now = Get-Date
  $next = @{}
  foreach ($a in $apps) {
    if ($null -eq $script:seenApps) { $next[$a.Name] = [datetime]::MinValue; continue }
    $first = if ($script:seenApps.ContainsKey($a.Name)) { $script:seenApps[$a.Name] } else { $now }
    $next[$a.Name] = $first
    if (($now - $first).TotalSeconds -le 10) {
      if ($a.Muted) { [Mixer]::Mute($a.Name, $false); Write-Log "auto-unmute: $($a.Name) opened muted, unmuted it" }
      if ($a.Vol -eq 0) { [Mixer]::Set($a.Name, 100); Write-Log "auto-unmute: $($a.Name) opened at 0 volume, set it to 100" }
    }
  }
  $script:seenApps = $next
}
function Switch-Mixer {
  $script:mixOpen = -not $script:mixOpen
  $btnVolT.Text = 'Volume  ' + $(if ($script:mixOpen) { [char]0x25B4 } else { [char]0x25BE })
  $pnlMixer.Visible = $script:mixOpen
  if ($script:mixOpen) { Update-Mixer -Force }
  else { Update-HomeLayout }
}
$cardHomeAll.add_Resize({
  $btnBrightMax.Left = $cardHomeAll.Width - $btnBrightMax.Width - 18
  $btnBrightMin.Left = $btnBrightMax.Left - $btnBrightMin.Width - 8
  $flowHomeAll.Size = New-Object System.Drawing.Size(($cardHomeAll.Width - 38), ([math]::Max(40, $cardHomeAll.Height - 60)))
  if ($script:brightReady) { Update-BrightRowWidths }
})
$gridHome.Controls.Add($cardHomeAll, 0, 0)
$gridHome.SetColumnSpan($cardHomeAll, 2)

# Monitor light ring on Home (same control as the Lights page, kept in sync by Update-Ring)
$cardHomeRing = New-Card
Add-CardTitle $cardHomeRing 'Monitor light ring' 'Looking for the monitor...'
$lblHomeRingSub = $cardHomeRing.Controls[1]
$segHomeRing = Place $cardHomeRing (New-Segment @(@('on', 'On'), @('off', 'Off')) 'on' {
  Set-Ring $segHomeRing.Tag.Value
} 200) 400 26
$segHomeRing.Visible = $false
$cardHomeRing.add_Resize({ $segHomeRing.Left = $cardHomeRing.Width - $segHomeRing.Width - 22 })
# Light ring card is off Home by default; it can be added in Settings > Customize (Update-HomeLayout places it)

# Brightness card (spans both columns, one slider per monitor)
$cardHomeBright = New-Card
Add-CardTitle $cardHomeBright 'Monitors' ''
$btnHomeDisplays = Place $cardHomeBright (New-Button 'Displays' 'ghost' { Show-Page 'displays' }) 500 14 110 32
$flowHomeBright = New-Object System.Windows.Forms.FlowLayoutPanel
$flowHomeBright.BackColor = $TH.Card; $flowHomeBright.FlowDirection = 'TopDown'; $flowHomeBright.WrapContents = $false
[void](Place $cardHomeBright $flowHomeBright 20 54 400 100)
$cardHomeBright.add_Resize({
  $btnHomeDisplays.Left = $cardHomeBright.Width - $btnHomeDisplays.Width - 18
  $flowHomeBright.Size = New-Object System.Drawing.Size(($cardHomeBright.Width - 38), ([math]::Max(40, $cardHomeBright.Height - 60)))
  if ($script:brightReady) { Update-BrightRowWidths }
})
$gridHome.Controls.Add($cardHomeBright, 0, 1)
$gridHome.SetColumnSpan($cardHomeBright, 2)

function New-TimerCard([string]$title, [string]$verb, [int]$h, [int]$m, [scriptblock]$onChange, [scriptblock]$onStart, [string]$nowText, [scriptblock]$onNow) {
  $card = New-Card
  Add-CardTitle $card $title ''
  # Compact: countdown top right, one row of controls
  $big = Place $card (New-Label '0:00' $F.Title $TH.Dim) 300 16
  $sub = Place $card (New-Label 'No timer running' $F.Small $TH.Muted) 23 45
  $tips.SetToolTip($sub, $verb)
  $sh = Place $card (New-Stepper 0 23 $h 1 { param($v) "$v h" } $onChange 120) 22 74
  $sm = Place $card (New-Stepper 0 55 $m 5 { param($v) "$v m" } $onChange 120) 150 74
  $start = Place $card (New-Button 'Start timer' 'accent' $onStart) 284 74 120 40
  [void](Place $card (New-Button $nowText 'field' $onNow) 412 74 120 40)
  $big.Tag = $card
  $big.add_TextChanged({ param($snd, $e) $snd.Left = $snd.Tag.Width - $snd.Width - 22 })
  $card.Tag = $big
  $card.add_Resize({ param($snd, $e) $snd.Tag.Left = $snd.Width - $snd.Tag.Width - 22 })
  return @{ Card = $card; Big = $big; Sub = $sub; H = $sh; M = $sm; Start = $start }
}
$script:scr = New-TimerCard 'Screen' 'Turn screen off in' ([int]$cfg.ScreenH) ([int]$cfg.ScreenM) { Save-FromControls } { Switch-OffTimer } 'Off now' { Start-Sleep -Milliseconds 600; Invoke-ScreenOff }
$script:slp = New-TimerCard 'Sleep' 'Put PC to sleep in' ([int]$cfg.SleepH) ([int]$cfg.SleepM) { Save-FromControls } { Switch-SleepTimer } 'Sleep now' { Invoke-SleepNow }
# Screen and Sleep timers as one full-width unit
$cardTimers = New-Card
$cardTimers.Padding = New-Object System.Windows.Forms.Padding(0)
$gridTimers = New-Object System.Windows.Forms.TableLayoutPanel
$gridTimers.Dock = 'Fill'; $gridTimers.BackColor = $TH.Card; $gridTimers.ColumnCount = 2; $gridTimers.RowCount = 1
[void]$gridTimers.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 50)))
[void]$gridTimers.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 50)))
[void]$gridTimers.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
$cardTimers.Controls.Add($gridTimers)
foreach ($tc in @($script:scr, $script:slp)) { $tc.Card.Margin = New-Object System.Windows.Forms.Padding(0) }
$gridTimers.Controls.Add($script:scr.Card, 0, 0)
$gridTimers.Controls.Add($script:slp.Card, 1, 0)
$gridHome.Controls.Add($cardTimers, 0, 2)
$gridHome.SetColumnSpan($cardTimers, 2)

# Routines card
$cardRoutines = New-Card
Add-CardTitle $cardRoutines 'Routines' 'One click runs everything in it'
$flowRoutines = New-Object System.Windows.Forms.FlowLayoutPanel
$flowRoutines.BackColor = $TH.Card; $flowRoutines.AutoScroll = $true; $flowRoutines.FlowDirection = 'LeftToRight'; $flowRoutines.WrapContents = $true
[void](Place $cardRoutines $flowRoutines 20 74 300 150)
$btnNewRoutineHome = Place $cardRoutines (New-Button '+ New routine' 'field' { Edit-Routine -1; Show-Page 'routines' }) 400 14 140 34
# Three routines per row on Home
function Get-RoutineColWidth { return [int][math]::Max(160, [math]::Floor(($flowRoutines.ClientSize.Width - 24 - 16) / 3)) }
$cardRoutines.add_Resize({
  $flowRoutines.Size = New-Object System.Drawing.Size(($cardRoutines.Width - 38), ([math]::Max(40, $cardRoutines.Height - 74 - 14)))
  $btnNewRoutineHome.Left = $cardRoutines.Width - $btnNewRoutineHome.Width - 18
  $cw = Get-RoutineColWidth
  foreach ($c in $flowRoutines.Controls) { if ($c -is [System.Windows.Forms.Button]) { $c.Width = $cw } }
})
$gridHome.Controls.Add($cardRoutines, 0, 3)
$gridHome.SetColumnSpan($cardRoutines, 2)

# Lights card
$cardLights = New-Card
Add-CardTitle $cardLights 'Lights' 'Click a preset to switch color'
$flowQuick = New-Object System.Windows.Forms.FlowLayoutPanel
$flowQuick.BackColor = $TH.Card; $flowQuick.AutoScroll = $true
[void](Place $cardLights $flowQuick 20 74 300 120)
$btnLOn   = Place $cardLights (New-Button 'Lights on' 'field' { Set-LightsOn }) 22 240 100 36
$btnLOff  = Place $cardLights (New-Button 'Lights off' 'field' { Set-LightsOff }) 128 240 100 36
$btnLMore = Place $cardLights (New-Button 'All colors' 'ghost' { Show-Page 'lights' }) 234 240 100 36
$cardLights.add_Resize({
  $flowQuick.Size = New-Object System.Drawing.Size(($cardLights.Width - 38), ([math]::Max(40, $cardLights.Height - 74 - 62)))
  foreach ($b in @($btnLOn, $btnLOff, $btnLMore)) { $b.Top = $cardLights.Height - 54 }
})
# Lights card is off Home by default; it can be added in Settings > Customize

# ---------- LIGHTS ----------
$pgLights = New-Page 'lights'
$gridLights = New-Grid $pgLights 2 2
$gridLights.ColumnStyles[0].Width = 58; $gridLights.ColumnStyles[1].Width = 42
$gridLights.RowStyles[0].SizeType = 'Absolute'; $gridLights.RowStyles[0].Height = 96
$gridLights.RowStyles[1].Height = 100

# Monitor light ring over DDC/CI (monitors the library marks as having one, e.g. Samsung Odyssey OLED G6)
$cardRing = New-Card
Add-CardTitle $cardRing 'Monitor light ring' 'Looking for the monitor...'
$lblRingSub = $cardRing.Controls[1]
$segRing = Place $cardRing (New-Segment @(@('on', 'On'), @('off', 'Off')) 'on' {
  Set-Ring $segRing.Tag.Value
} 200) 400 26
$segRing.Visible = $false
function Set-Ring([string]$state) {
  [Ddc]::WantRing($state -eq 'on')
  Set-SegmentValue $segRing $state
  Set-SegmentValue $segHomeRing $state
  Write-Log "monitor light ring -> $state"
}
$cardRing.add_Resize({ $segRing.Left = $cardRing.Width - $segRing.Width - 22 })
function Update-Ring {
  $st = [Ddc]::RingState
  if ($st -lt 0) {
    $segRing.Visible = $false; $segHomeRing.Visible = $false
    $lblRingSub.Text = if ([Ddc]::Busy) { 'Looking for the monitor...' } else { "The monitor isn't answering. Check DDC/CI is on in its menu, then Rescan on Displays." }
    $lblHomeRingSub.Text = $lblRingSub.Text
    return
  }
  $segRing.Visible = $true; $segHomeRing.Visible = $true
  $rn = @([Ddc]::Monitors | Where-Object { $_.HasRing } | ForEach-Object { Get-MonitorLabel $_ 0 }) | Select-Object -First 1
  $rt = if ($rn) { "$rn rear lighting" } else { 'Rear lighting' }
  $lblRingSub.Text = $rt; $lblHomeRingSub.Text = $rt
  if (-not [Ddc]::RingBusy) { $v = $(if ($st -eq 1) { 'on' } else { 'off' }); Set-SegmentValue $segRing $v; Set-SegmentValue $segHomeRing $v }
}
$gridLights.Controls.Add($cardRing, 0, 0)
$gridLights.SetColumnSpan($cardRing, 2)

$cardPresets = New-Card
$lblPresetsTitle = Place $cardPresets (New-Label 'Presets' $F.Title $TH.Text) 22 18
$lblPresetsSub = Place $cardPresets (New-Label 'Click a color to turn the lights that color' $F.Small $TH.Muted) 23 45
$flowPresets = New-Object System.Windows.Forms.FlowLayoutPanel
$flowPresets.BackColor = $TH.Card; $flowPresets.AutoScroll = $true
[void](Place $cardPresets $flowPresets 22 78 300 300)
$cardPresets.add_Resize({ $flowPresets.Size = New-Object System.Drawing.Size(($cardPresets.Width - 40), ([math]::Max(60, $cardPresets.Height - 94))) })
$gridLights.Controls.Add($cardPresets, 0, 1)

$cardCustom = New-Card
Add-CardTitle $cardCustom 'Custom color' 'Slide to mix; the lights follow'
$pnlPreview = New-Object RoundPanel
$pnlPreview.Radius = 16
[void](Place $cardCustom $pnlPreview 22 78 260 70)
$script:syncing = $false
$script:selHex = $cfg.LightColor
function New-Channel($label, $y, $tint) {
  [void](Place $cardCustom (New-Label $label $F.Bold $tint) 22 ($y + 5))
  $t = New-Object FlatSlider
  $t.Minimum = 0; $t.Maximum = 255; $t.BackColor = $TH.Card; $t.FillColor = $tint
  [void](Place $cardCustom $t 44 $y 170 30)
  $v = New-Label '0' $F.Bold $TH.Text
  [void](Place $cardCustom $v 224 ($y + 5))
  $t.add_ValueChanged({ if (-not $script:syncing) { Set-SelectionFromRgb; Request-Apply } })
  return @($t, $v)
}
$trkR, $valR = New-Channel 'R' 168 (C '#FF6B6B')
$trkG, $valG = New-Channel 'G' 206 (C '#5BE37D')
$trkB, $valB = New-Channel 'B' 244 (C '#6B9BFF')
[void](Place $cardCustom (New-Label 'Hex  #' $F.Base $TH.Muted) 22 293)
$wrapHex = New-RoundText 110
$txtHex = $wrapHex.Tag
$txtHex.MaxLength = 6
[void](Place $cardCustom $wrapHex 78 286)
$txtHex.add_TextChanged({
  if ($script:syncing) { return }
  $h = $txtHex.Text.Trim().TrimStart('#')
  if ($h -match '^[0-9A-Fa-f]{6}$') { Set-Selection $h.ToUpper() 'hex'; Request-Apply }
})
[void](Place $cardCustom (New-Button 'Save as preset' 'field' { Add-Preset ('#' + $script:selHex) $script:selHex }) 22 334 160 38)
$cardCustom.add_Resize({
  $pnlPreview.Width = $cardCustom.Width - 44
  foreach ($t in @($trkR, $trkG, $trkB)) { $t.Width = [math]::Max(80, $cardCustom.Width - 44 - 22 - 56) }
  foreach ($v in @($valR, $valG, $valB)) { $v.Left = $cardCustom.Width - 58 }
})
$gridLights.Controls.Add($cardCustom, 1, 1)

$applyTimer = New-Object System.Windows.Forms.Timer
$applyTimer.Interval = 350
$applyTimer.add_Tick({ $applyTimer.Stop(); Invoke-ApplySelection })
function Request-Apply { $applyTimer.Stop(); $applyTimer.Start() }
function Invoke-ApplySelection {
  $cfg.LightColor = $script:selHex
  Save-Settings
  Set-LightsOn
}
function Set-Selection([string]$hex, [string]$from) {
  $script:selHex = $hex
  $c = ConvertTo-Color $hex
  $script:syncing = $true
  if ($from -ne 'track') { $trkR.Value = $c.R; $trkG.Value = $c.G; $trkB.Value = $c.B }
  if ($from -ne 'hex') { $txtHex.Text = $hex }
  $script:syncing = $false
  $valR.Text = [string]$c.R; $valG.Text = [string]$c.G; $valB.Text = [string]$c.B
  $pnlPreview.BackColor = $c
  Update-TileOutlines
}
function Set-SelectionFromRgb { Set-Selection ('{0:X2}{1:X2}{2:X2}' -f $trkR.Value, $trkG.Value, $trkB.Value) 'track' }
function Set-TileOutline($ctl) {
  if ($ctl -is [System.Windows.Forms.Button] -and $ctl.Tag -is [string] -and $ctl.Tag -match '^[0-9A-Fa-f]{6}$') {
    $ctl.FlatAppearance.BorderColor = if ($ctl.Tag -eq $cfg.LightColor -and -not $script:lightsAreOff) { $TH.Text } else { $TH.Card }
  }
}
function Update-TileOutlines {
  foreach ($fl in @($flowPresets, $flowQuick)) {
    foreach ($ctl in $fl.Controls) {
      Set-TileOutline $ctl
      if ($ctl -is [System.Windows.Forms.Panel]) { foreach ($inner in $ctl.Controls) { Set-TileOutline $inner } }
    }
  }
}

# Preset tile with name and remove button
function New-PresetTile([int]$index) {
  $p = $script:presets[$index]
  $wrap = New-Object System.Windows.Forms.Panel
  $wrap.Size = New-Object System.Drawing.Size(104, 106); $wrap.Margin = New-Object System.Windows.Forms.Padding(0, 0, 10, 10)
  $wrap.BackColor = $TH.Card
  $tile = New-ColorTile $p.Hex $p.Name 104 76 { param($s, $e) Set-Selection $s.Tag; Invoke-ApplySelection }
  [void](Place $wrap $tile 0 0)
  $rm = New-Button 'x' 'field' { param($s, $e) $script:presets.RemoveAt([int]$s.Tag); Save-Presets; Show-Presets }
  $rm.Tag = $index; $rm.Font = $F.Small; $rm.Size = New-Object System.Drawing.Size(22, 22); $rm.Radius = 11
  $tips.SetToolTip($rm, "Remove $($p.Name)")
  [void](Place $wrap $rm 78 4)
  $rm.BringToFront()
  $l = New-Label $p.Name $F.Small $TH.Muted
  $l.AutoSize = $false; $l.Size = New-Object System.Drawing.Size(104, 24); $l.TextAlign = 'MiddleCenter'; $l.AutoEllipsis = $true
  [void](Place $wrap $l 0 80)
  return $wrap
}
function Show-Presets {
  $lblPresetsTitle.Text = 'Presets'
  $lblPresetsSub.Text = 'Click a color to turn the lights that color'
  $flowPresets.SuspendLayout(); $flowPresets.Controls.Clear()
  for ($i = 0; $i -lt $script:presets.Count; $i++) { $flowPresets.Controls.Add((New-PresetTile $i)) }
  $add = New-Button "+`nAdd preset" 'field' { Show-AddPicker }
  $add.Size = New-Object System.Drawing.Size(104, 76); $add.Margin = New-Object System.Windows.Forms.Padding(0, 0, 10, 10)
  $flowPresets.Controls.Add($add)
  $flowPresets.ResumeLayout()
  Show-QuickPresets
  Update-TileOutlines
}
function Show-QuickPresets {
  $flowQuick.SuspendLayout(); $flowQuick.Controls.Clear()
  foreach ($p in $script:presets) {
    $flowQuick.Controls.Add((New-ColorTile $p.Hex $p.Name 70 52 { param($s, $e) Set-Selection $s.Tag; Invoke-ApplySelection }))
  }
  $flowQuick.ResumeLayout()
}
function Add-Preset([string]$name, [string]$hex) {
  [void]$script:presets.Add(@{ Name = $name; Hex = $hex })
  Save-Presets
  Show-Presets
  if ($script:editIdx -ne $null) { Edit-Routine $script:editIdx }
}

$script:baseHues = @(
  @('Red','FF0000'), @('Orange','FF4000'), @('Yellow','FFB000'), @('Lime','80FF00'),
  @('Green','00FF00'), @('Teal','00FF80'), @('Cyan','00FFFF'), @('Sky blue','0080FF'),
  @('Blue','0000FF'), @('Purple','8000FF'), @('Magenta','FF00FF'), @('Pink','FF0080'), @('White','FFFFFF')
)
function Show-AddPicker {
  $lblPresetsTitle.Text = 'Add preset'
  $lblPresetsSub.Text = 'Step 1 of 2: pick a color'
  $flowPresets.SuspendLayout(); $flowPresets.Controls.Clear()
  foreach ($h in $script:baseHues) {
    $b = New-ColorTile $h[1] $h[0] 104 60 { param($s, $e) Show-ShadePicker $s.Text $s.Tag }
    $b.Text = $h[0]; $b.ForeColor = Get-TextColor (ConvertTo-Color $h[1]); $b.Font = $F.Bold
    $flowPresets.Controls.Add($b)
  }
  $cx = New-Button 'Cancel' 'field' { Show-Presets }
  $cx.Size = New-Object System.Drawing.Size(104, 60); $cx.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 8)
  $flowPresets.Controls.Add($cx)
  $flowPresets.ResumeLayout()
}
function Show-ShadePicker([string]$name, [string]$hex) {
  $script:pickName = $name; $script:pickHex = $null
  $lblPresetsTitle.Text = "Add preset: $name"
  $lblPresetsSub.Text = 'Step 2 of 2: click a shade to try it on your lights, then add it'
  $flowPresets.SuspendLayout(); $flowPresets.Controls.Clear()
  $shades = Get-Shades $hex
  for ($i = 0; $i -lt $shades.Count; $i++) {
    $b = New-ColorTile $shades[$i] "$name $($i + 1)" 80 64 {
      param($s, $e)
      $script:pickHex = [string]$s.Tag; $script:pickNum = $s.AccessibleName
      Set-Selection $script:pickHex; Invoke-ApplySelection
      $script:btnAddShade.Enabled = $true; Set-ButtonKind $script:btnAddShade 'accent'
    }
    $b.AccessibleName = [string]($i + 1)
    $flowPresets.Controls.Add($b)
    if (($i + 1) % 5 -eq 0) { $flowPresets.SetFlowBreak($b, $true) }
  }
  $script:btnAddShade = New-Button 'Add as preset' 'field' { if ($script:pickHex) { Add-Preset "$($script:pickName) $($script:pickNum)" $script:pickHex } }
  $script:btnAddShade.Enabled = $false; $script:btnAddShade.Size = New-Object System.Drawing.Size(160, 42)
  $script:btnAddShade.Margin = New-Object System.Windows.Forms.Padding(0, 10, 8, 8)
  $flowPresets.Controls.Add($script:btnAddShade)
  $bk = New-Button '< Colors' 'field' { Show-AddPicker }
  $bk.Size = New-Object System.Drawing.Size(100, 42); $bk.Margin = New-Object System.Windows.Forms.Padding(0, 10, 8, 8)
  $flowPresets.Controls.Add($bk)
  $cx = New-Button 'Cancel' 'ghost' { Show-Presets }
  $cx.Size = New-Object System.Drawing.Size(90, 42); $cx.Margin = New-Object System.Windows.Forms.Padding(0, 10, 8, 8)
  $flowPresets.Controls.Add($cx)
  $flowPresets.ResumeLayout()
  Update-TileOutlines
}

# ---------- DISPLAYS (monitor brightness over DDC/CI) ----------
$pgDisplays = New-Page 'displays'
$gridDisplays = New-Grid $pgDisplays 1 2
$gridDisplays.RowStyles[1].SizeType = 'Absolute'; $gridDisplays.RowStyles[1].Height = 400
$cardBright = New-Card
$lblBrightTitle = Place $cardBright (New-Label 'Brightness' $F.Title $TH.Text) 22 18
$lblBrightSub = Place $cardBright (New-Label 'Looking for monitors...' $F.Small $TH.Muted) 23 45
$btnRescan = Place $cardBright (New-Button 'Rescan' 'ghost' { Start-DisplayScan }) 500 16 100 34
$flowBright = New-Object System.Windows.Forms.FlowLayoutPanel
$flowBright.BackColor = $TH.Card; $flowBright.AutoScroll = $true; $flowBright.FlowDirection = 'TopDown'; $flowBright.WrapContents = $false
[void](Place $cardBright $flowBright 20 80 400 300)
function Set-BrightRowLayout($row) {
  $st = $row.Tag; $w = $row.Width
  if ($st.Compact) {
    $pw = if ($st.Power) { $st.Power.Width + 12 } else { 0 }
    if ($st.Desk) { $pw += $st.Desk.Width + 8 }
    if ($st.Pad) { $pw += $st.Pad }
    $tx = 210; $tw = $w - $tx - 78 - $pw; $ty = 6; $st.Val.Left = $w - 66 - $pw; $st.Val.Top = 9
    if ($st.Power) { $st.Power.Left = $w - $st.Power.Width - 6; $st.Power.Top = 5 }
    if ($st.Desk) { $st.Desk.Left = $(if ($st.Power) { $st.Power.Left - 8 } else { $w - 6 }) - $st.Desk.Width; $st.Desk.Top = 5 }
  }
  else { $tx = 10; $tw = $w - 110; $ty = 52; $st.Val.Left = $w - 84; $st.Val.Top = 50 }
  $st.Track.SetBounds($tx, $ty, [math]::Max(60, $tw), 30)
  $inset = 10
  for ($k = 0; $k -lt $st.Marks.Count; $k++) {
    $pct = $script:snapPoints[$k]
    $st.Marks[$k].Left = [int]($tx + $inset + ($st.Track.Width - 2 * $inset) * $pct / 100) - 1
    $st.Marks[$k].Top = $ty + 28
  }
}
function Update-BrightRowWidths {
  if ($pnlMixer -and $flowHomeAll) { $pnlMixer.Width = [math]::Max(260, $flowHomeAll.ClientSize.Width - 4) }
  foreach ($fl in @($flowBright, $flowHomeBright, $flowHomeAll, $pnlMixer)) {
    if (-not $fl) { continue }
    $w = [math]::Max(260, $fl.ClientSize.Width - $(if ($fl -eq $flowBright) { 24 } else { 4 }))
    foreach ($row in $fl.Controls) {
      if ($row -is [RoundPanel] -and $row.Tag -is [hashtable]) { $row.Width = $w; Set-BrightRowLayout $row }
    }
  }
}
$script:brightReady = $true
$cardBright.add_Resize({
  $btnRescan.Left = $cardBright.Width - $btnRescan.Width - 20
  $flowBright.Size = New-Object System.Drawing.Size(($cardBright.Width - 38), ([math]::Max(60, $cardBright.Height - 96)))
  Update-BrightRowWidths
})
$gridDisplays.Controls.Add($cardBright, 0, 0)

# Monitor library: tells Control Station what each monitor model can do (light ring, how it turns off)
$cardLib = New-Card
Add-CardTitle $cardLib 'Monitor library' "Control Station uses this to know what each monitor can do. Monitors that aren't listed just get brightness."
$flowLib = New-Object System.Windows.Forms.FlowLayoutPanel
$flowLib.BackColor = $TH.Card; $flowLib.AutoScroll = $true; $flowLib.FlowDirection = 'TopDown'; $flowLib.WrapContents = $false
[void](Place $cardLib $flowLib 20 76 400 260)
$cardLib.add_Resize({
  $flowLib.Size = New-Object System.Drawing.Size(($cardLib.Width - 38), ([math]::Max(60, $cardLib.Height - 90)))
  if ($script:featuresReady) { Update-LibRowWidths }
})
$gridDisplays.Controls.Add($cardLib, 0, 1)
function New-LibHeading([string]$text) {
  $l = New-Label $text $F.Bold $TH.Muted
  $l.Margin = New-Object System.Windows.Forms.Padding(2, 6, 0, 6)
  return $l
}
# Row with a name on the left, a note next to it, and buttons pinned to the right (Update-LibRowWidths lays them out)
function New-LibRow([string]$title, [string]$sub, $buttons) {
  $row = New-Object RoundPanel
  $row.Radius = 14; $row.BackColor = $TH.Field
  $row.Size = New-Object System.Drawing.Size(400, 46); $row.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 6)
  $l = Place $row (New-Label $title $F.Bold $TH.Text) 16 11
  $sl = $null
  if ($sub) { $sl = Place $row (New-Label $sub $F.Small $TH.Muted) 200 14 }
  $btns = @($buttons | Where-Object { $_ })
  foreach ($b in $btns) { $row.Controls.Add($b) }
  $row.Tag = @{ Title = $l; Sub = $sl; Buttons = $btns }
  return $row
}
function Update-LibRowWidths {
  if (-not $flowLib) { return }
  $w = [math]::Max(300, $flowLib.ClientSize.Width - 24)
  foreach ($row in $flowLib.Controls) {
    if (-not ($row -is [RoundPanel] -and $row.Tag -is [hashtable] -and $row.Tag.ContainsKey('Buttons'))) { continue }
    $row.Width = $w
    $x = $w - 6
    foreach ($b in $row.Tag.Buttons) { $x -= $b.Width; $b.Left = $x; $b.Top = 5; $x -= 8 }
    if ($row.Tag.Sub) { $row.Tag.Sub.Left = $row.Tag.Title.Right + 14 }
  }
}
function New-LibButton([string]$text, [string]$kind, [int]$w, $tag, $action) {
  $b = New-Button $text $kind $action
  $b.Size = New-Object System.Drawing.Size($w, 36); $b.Radius = 10; $b.Tag = $tag
  return $b
}
function Set-LibraryChanged {
  Save-Library
  Update-MonitorModels
  Update-Features
  Show-Library
}
function Add-LibraryEntry([string]$name, [string]$match) {
  $name = $name.Trim()
  if (-not $name) { return }
  if (-not $match) { $match = $name }
  [void]$script:library.Add(@{ Name = $name; Match = $match; Ring = $false; Off = 'power' })
  Write-Log "monitor library: added $name (match: $match)"
  Set-LibraryChanged
}
function Show-Library {
  if ($null -eq $script:monNames) { $script:monNames = Get-MonitorNames }
  $flowLib.SuspendLayout(); $flowLib.Controls.Clear()
  $flowLib.Controls.Add((New-LibHeading 'Plugged in now'))
  foreach ($c in $script:activeMons) {
    $nm = if ($c.Name) { $c.Name } else { 'Built-in or unnamed screen' }
    $e = Find-LibraryEntry $c.Name $c.Code
    if ($e) {
      $what = @()
      if ($e.Ring) { $what += 'light ring' }
      $what += $(if ($e.Off -eq 'cover') { 'turns off with a black screen' } else { 'turns off with power off' })
      $flowLib.Controls.Add((New-LibRow $nm "$($c.Code)   In library: $($what -join ', ')" @()))
    } else {
      $add = New-LibButton 'Add to library' 'accent' 150 @{ Name = $nm; Match = $(if ($c.Name) { "$($c.Name),$($c.Code)" } else { $c.Code }) } {
        param($snd, $ev) Add-LibraryEntry $snd.Tag.Name $snd.Tag.Match
      }
      $flowLib.Controls.Add((New-LibRow $nm "$($c.Code)   Not in library: brightness only" @($add)))
    }
  }
  if ($script:activeMons.Count -eq 0) { $flowLib.Controls.Add((New-LibHeading 'No monitors found yet')) }
  $flowLib.Controls.Add((New-LibHeading 'Library'))
  for ($i = 0; $i -lt $script:library.Count; $i++) {
    $e = $script:library[$i]
    $rm = New-LibButton 'Remove' 'danger' 100 $i { param($snd, $ev) $script:library.RemoveAt([int]$snd.Tag); Set-LibraryChanged }
    $off = New-LibButton $(if ($e.Off -eq 'cover') { 'Off: black screen' } else { 'Off: power off' }) 'field' 170 $i {
      param($snd, $ev) $x = $script:library[[int]$snd.Tag]; $x.Off = $(if ($x.Off -eq 'cover') { 'power' } else { 'cover' }); Set-LibraryChanged
    }
    $tips.SetToolTip($off, "How 'Turn screen off' works on this monitor. Black screen is for monitors that ignore power off (on an OLED, black = pixels off).")
    $ring = New-LibButton $(if ($e.Ring) { 'Light ring: yes' } else { 'Light ring: no' }) $(if ($e.Ring) { 'accent' } else { 'field' }) 150 $i {
      param($snd, $ev) $x = $script:library[[int]$snd.Tag]; $x.Ring = -not $x.Ring; Set-LibraryChanged
    }
    $flowLib.Controls.Add((New-LibRow $e.Name "Matches: $($e.Match)" @($rm, $off, $ring)))
  }
  # Add a monitor by name (one that isn't plugged in right now, or a different model)
  $addRow = New-Object System.Windows.Forms.Panel
  $addRow.BackColor = $TH.Card
  $addRow.Size = New-Object System.Drawing.Size(500, 46); $addRow.Margin = New-Object System.Windows.Forms.Padding(0, 4, 0, 6)
  $wrapLibName = New-RoundText 320
  $script:txtLibName = $wrapLibName.Tag
  [void](Place $addRow $wrapLibName 0 4)
  $btnLibAdd = New-LibButton 'Add monitor' 'field' 140 $null { Add-LibraryEntry $script:txtLibName.Text '' }
  [void](Place $addRow $btnLibAdd 330 5)
  $tips.SetToolTip($wrapLibName, 'Type the monitor name or model, e.g. Odyssey G60SD')
  $flowLib.Controls.Add($addRow)
  $flowLib.ResumeLayout()
  Update-LibRowWidths
}

$script:ddcVer = -1
$script:ddcKeys = ''
$script:ddcRows = @()
$script:brightSync = $false
$script:brightTouched = [datetime]::MinValue
$script:monNames = $null

# Monitor names from Windows (WmiMonitorID). Key = DISPLAY\<model code>\<instance>. Also remembers which are plugged in now.
$script:activeMons = @()
function Get-MonitorNames {
  $map = @{}
  $active = @()
  try {
    foreach ($m in @(Get-CimInstance -Namespace root\wmi -ClassName WmiMonitorID -ErrorAction Stop)) {
      $name = (($m.UserFriendlyName | Where-Object { $_ -ge 32 -and $_ -lt 127 } | ForEach-Object { [char]$_ }) -join '').Trim()
      $key = ($m.InstanceName -replace '_\d+$', '').ToUpper()
      $map[$key] = $name
      if ($m.Active) {
        $parts = $key.Split('\')
        $code = if ($parts.Count -ge 2) { $parts[1] } else { '' }
        $active += @{ Key = $key; Name = $name; Code = $code }
      }
    }
  } catch { Write-Log "monitor names: $($_.Exception.Message)" }
  $script:activeMons = $active
  return $map
}
function Get-MonitorLabel($m, [int]$i) {
  if ($null -eq $script:monNames) { $script:monNames = Get-MonitorNames }
  $id = [string]$m.DevId
  if ($id) {
    $parts = ($id -replace '^\\\\\?\\', '').Split('#')
    if ($parts.Count -ge 3) {
      $key = ($parts[0..2] -join '\').ToUpper()
      if ($script:monNames.ContainsKey($key) -and $script:monNames[$key]) { return $script:monNames[$key] }
    }
  }
  if ($m.Wmi) { return 'Built-in screen' }
  if ($m.Desc -and $m.Desc -notmatch 'Generic') { return $m.Desc }
  return "Display $($i + 1)"
}

# ---- Monitor library: which plugged-in monitors have a light ring, and which need the black cover to turn off
function Find-LibraryEntry([string]$name, [string]$code) {
  foreach ($e in $script:library) {
    if ($name -and $e.Name -eq $name) { return $e }
    foreach ($f in ([string]$e.Match).Split(',')) {
      $f = $f.Trim()
      if ($f.Length -lt 3) { continue }
      if ($code -and $code -eq $f) { return $e }
      if ($name -and $name.IndexOf($f, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return $e }
    }
  }
  return $null
}
$script:hasRing = $false
$script:seenCodes = @{}
function Update-MonitorModels {
  $script:monNames = Get-MonitorNames
  $ring = @(); $cover = @()
  foreach ($c in $script:activeMons) {
    if ($c.Code) { $script:seenCodes[$c.Code] = $true }
    $e = Find-LibraryEntry $c.Name $c.Code
    if (-not $e) { continue }
    if ($e.Ring) { $ring += $c.Code }
    if ($e.Off -eq 'cover') { $cover += $c.Code }
  }
  $script:hasRing = ($ring.Count -gt 0)
  [Ddc]::SetModels([string[]]$ring, [string[]]$cover)
  $seen = @($script:activeMons | ForEach-Object { "$(if ($_.Name) { $_.Name } else { '(no name)' }) [$($_.Code)]" }) -join ', '
  Write-Log "monitor library: plugged in $seen; light ring [$($ring -join ',')]; black-cover off [$($cover -join ',')]"
}
function Start-DisplayScan {
  $lblBrightSub.Text = 'Looking for monitors...'
  Update-MonitorModels
  if ($script:featuresReady) { Update-Features; Show-Library }
}
$script:snapPoints = @(25, 50, 75, 100)
function New-BrightRow([string]$title, [string]$sub, [int]$val, [bool]$enabled, [int]$idx, [bool]$accent, [bool]$compact) {
  $row = New-Object RoundPanel
  $row.Radius = 14; $row.BackColor = $TH.Field
  $row.Size = New-Object System.Drawing.Size(400, $(if ($compact) { 46 } else { 92 }))
  $row.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, $(if ($compact) { 6 } else { 10 }))
  $l = Place $row (New-Label $title $F.Bold $(if ($accent) { $TH.Accent } else { $TH.Text })) 16 12
  $s2 = $null
  if ($compact) {
    $l.AutoSize = $false; $l.AutoEllipsis = $true; $l.Size = New-Object System.Drawing.Size(190, 24); $l.Top = 11
    if (-not $enabled) { $l.ForeColor = $TH.Dim; $tips.SetToolTip($l, "Not responding: $sub") }
  } else { $s2 = Place $row (New-Label $sub $F.Small $TH.Muted) 17 36 }
  $t = New-Object FlatSlider
  $t.Minimum = 0; $t.Maximum = 100; $t.BackColor = $TH.Field
  $t.SmallChange = 5; $t.LargeChange = 10; $t.Value = [math]::Max(0, [math]::Min(100, $val)); $t.Enabled = $enabled; $t.Tag = $idx
  [void](Place $row $t 10 52 300 30)
  $marks = @()
  foreach ($sp in $script:snapPoints) {
    $mk = New-Object System.Windows.Forms.Panel
    $mk.Size = New-Object System.Drawing.Size(2, 6); $mk.BackColor = $TH.Dim
    $row.Controls.Add($mk); $marks += $mk
  }
  $v = New-Label $(if ($enabled) { "$val" } else { '--' }) $F.Title $TH.Text
  [void](Place $row $v 330 50)
  $t.add_ValueChanged({
    param($snd, $e)
    if ($script:brightSync) { return }
    $script:brightTouched = Get-Date
    $pct = $snd.Value
    foreach ($sp in $script:snapPoints) {
      if ($pct -ne $sp -and [math]::Abs($pct - $sp) -le 3) {
        $script:brightSync = $true; $snd.Value = $sp; $script:brightSync = $false
        $pct = $sp; break
      }
    }
    $idx = [int]$snd.Tag
    if ($idx -lt 0) { [Ddc]::WantAll($pct) } else { [Ddc]::Want($idx, $pct) }
    $script:brightSync = $true
    foreach ($r in $script:ddcRows) {
      if (($r.Idx -eq $idx -or ($idx -lt 0 -and $r.Idx -ge 0)) -and $r.Track.Enabled) { $r.Track.Value = $pct; $r.Val.Text = "$pct" }
    }
    $script:brightSync = $false
  })
  $pseg = $null; $dbtn = $null
  if ($compact -and (Test-Item 'mon.off')) {
    # Turns just this screen off (or every screen, on the All screens row); moving the mouse onto it brings it back
    $pseg = New-Button $(if ($idx -lt 0) { 'Turn screens off' } else { 'Turn screen off' }) 'field' {
      param($snd, $e)
      $i = [int]$snd.Tag
      if ($i -ge 0) { Set-ScreenOff $i } else { $n = ([Ddc]::Monitors).Count; for ($k = 0; $k -lt $n; $k++) { Set-ScreenOff $k } }
    }
    $pseg.Tag = $idx; $pseg.Size = New-Object System.Drawing.Size(150, 36); $pseg.Radius = 10
    $tips.SetToolTip($pseg, 'Move the mouse onto the screen to turn it back on')
    $row.Controls.Add($pseg)
  }
  if ($compact -and (Test-Item 'mon.desk')) {
    # Show desktop on just this screen
    $dbtn = New-Button 'Show desktop' 'field' { param($snd, $e) Switch-Desktop ([int]$snd.Tag) }
    $dbtn.Tag = $idx; $dbtn.Size = New-Object System.Drawing.Size(150, 36); $dbtn.Radius = 10
    $tips.SetToolTip($dbtn, $(if ($idx -lt 0) { 'Minimize the apps on every screen' } else { 'Minimize the apps on this screen' }))
    $row.Controls.Add($dbtn)
  }
  $row.Tag = @{ Track = $t; Val = $v; Sub = $s2; Title = $l; Idx = $idx; Compact = $compact; Marks = $marks; Power = $pseg; Desk = $dbtn }
  return $row
}
function Update-Displays([switch]$Force) {
  $ver = [Ddc]::Version
  if (-not $Force -and $ver -eq $script:ddcVer) { return }
  $script:ddcVer = $ver
  Update-Ring
  $mons = [Ddc]::Monitors
  $keys = ($mons | ForEach-Object { "$($_.DevId)|$($_.Ok)" }) -join ';'
  $okCount = @($mons | Where-Object { $_.Ok }).Count
  if ($mons.Count -eq 0) { $lblBrightSub.Text = 'No monitors found yet' }
  elseif ($okCount -eq $mons.Count) { $lblBrightSub.Text = 'Drag a slider; it locks onto 25, 50, 75 and 100%' }
  else { $lblBrightSub.Text = "A greyed-out monitor didn't answer. Turn on DDC/CI in its on-screen menu, then Rescan." }
  if ($keys -ne $script:ddcKeys) {
    $script:ddcKeys = $keys
    # A monitor plugged in that the library hasn't looked at yet: match it, then this runs again after the rescan
    $newCodes = @($mons | ForEach-Object { $_.Model } | Where-Object { $_ -and -not $script:seenCodes.ContainsKey($_) })
    if ($newCodes.Count) { foreach ($c in $newCodes) { $script:seenCodes[$c] = $true }; Update-MonitorModels; if ($script:featuresReady) { Update-Features; Show-Library } }
    # Volume and mixer rows line up their sliders with the monitor rows (each button is 150 + 8 px)
    $nb = @(@('mon.off', 'mon.desk') | Where-Object { Test-Item $_ }).Count
    $script:rowPad = [math]::Max(0, $nb - 1) * 158
    $script:volRow.Tag.Pad = $script:rowPad
    foreach ($mr in $script:mixRows) { $mr.Pad = $script:rowPad }
    $log = @(for ($i = 0; $i -lt $mons.Count; $i++) { $m = $mons[$i]; "$(Get-MonitorLabel $m $i)=$(if ($m.Ok) { $m.Cur } else { $m.Error })" }) -join ', '
    Write-Log "displays: $log"
    $flowBright.SuspendLayout(); $flowBright.Controls.Clear()
    $flowHomeBright.SuspendLayout(); $flowHomeBright.Controls.Clear()
    $flowHomeAll.SuspendLayout(); $flowHomeAll.Controls.Clear()
    $script:ddcRows = @()
    if ($mons.Count -gt 1 -and (Test-Item 'home.both')) {
      # Master row: one slider and the actions for every screen at once
      $okm = @($mons | Where-Object { $_.Ok })
      $hall = New-BrightRow $(if ($mons.Count -eq 2) { 'Both screens' } else { 'All screens' }) 'Moves every slider together' $(if ($okm.Count) { $okm[0].Cur } else { 0 }) ($okm.Count -gt 0) -1 $true $true
      $flowHomeAll.Controls.Add($hall); $script:ddcRows += $hall.Tag
    }
    if (Test-Item 'home.volume') {
      $flowHomeAll.Controls.Add($script:volRow)
      $flowHomeAll.Controls.Add($pnlMixer)
    }
    if ($okCount -gt 1) {
      $first = @($mons | Where-Object { $_.Ok })[0]
      $all = New-BrightRow 'All monitors' 'Moves every slider together' $first.Cur $true -1 $true $false
      $flowBright.Controls.Add($all); $script:ddcRows += $all.Tag
    }
    for ($i = 0; $i -lt $mons.Count; $i++) {
      $m = $mons[$i]
      $name = Get-MonitorLabel $m $i
      $sub = if ($m.Ok) { $(if ($m.Wmi) { 'Built-in screen (Windows brightness)' } elseif ($m.Primary) { 'Main display' } else { 'Second display' }) } else { "Not responding: $($m.Error)" }
      $row = New-BrightRow $name $sub $m.Cur ([bool]$m.Ok) $i $false $false
      $flowBright.Controls.Add($row); $script:ddcRows += $row.Tag
      $hrow = New-BrightRow $name $sub $m.Cur ([bool]$m.Ok) $i $false $true
      $flowHomeBright.Controls.Add($hrow); $script:ddcRows += $hrow.Tag
    }
    if ($mons.Count -eq 0) { $flowHomeBright.Controls.Add((New-Label 'Looking for monitors...' $F.Small $TH.Dim)) }
    $flowBright.ResumeLayout(); $flowHomeBright.ResumeLayout(); $flowHomeAll.ResumeLayout()
    if ($script:featuresReady) { Update-HomeLayout }
    Update-BrightRowWidths
    Update-TrayBrightness
  } elseif (((Get-Date) - $script:brightTouched).TotalSeconds -gt 3) {
    $script:brightSync = $true
    foreach ($r in $script:ddcRows) {
      if ($r.Idx -ge 0 -and $r.Idx -lt $mons.Count) {
        $m = $mons[$r.Idx]
        if ($m.Ok -and $m.Cur -ge 0) { $r.Track.Value = [math]::Min(100, $m.Cur); $r.Val.Text = "$($m.Cur)" }
        if ($r.Sub) {
          if ($m.Error) { $r.Sub.Text = "Not responding: $($m.Error)" }
          elseif ($m.Ok) { $r.Sub.Text = if ($m.Primary) { 'Main display' } else { 'Second display' } }
        }
      }
    }
    $script:brightSync = $false
  }
}
# ---- Per-screen off: DDC power-off where the monitor supports it (HP), a black full-screen cover where it doesn't (Odyssey OLED: black = pixels off).
# Moving the mouse onto an off screen turns it back on.
$script:offScreens = @{}
function Switch-Desktop([int]$idx) {
  # One-way: minimizes everything on that screen (Control Station too, if it's there). Apps come back with Win+Tab.
  $mons = [Ddc]::Monitors
  if ($idx -lt 0) { for ($k = 0; $k -lt $mons.Count; $k++) { Switch-Desktop $k }; return }
  if ($idx -lt 0 -or $idx -ge $mons.Count) { return }
  $list = [Desk]::Hide([string]$mons[$idx].Device)
  Write-Log "desktop: $(Get-MonitorLabel $mons[$idx] $idx), minimized $($list.Count) app(s)"
  if ([System.Windows.Forms.Screen]::FromControl($form).DeviceName -eq [string]$mons[$idx].Device) { $form.WindowState = 'Minimized' }
}
$script:allOffTick = $null
$wakeTimer = New-Object System.Windows.Forms.Timer
$wakeTimer.Interval = 200
function Get-MonitorScreen($m) {
  foreach ($sc in [System.Windows.Forms.Screen]::AllScreens) { if ($sc.DeviceName -eq $m.Device) { return $sc } }
  return $null
}
function Set-ScreenOff([int]$idx) {
  $mons = [Ddc]::Monitors
  if ($idx -lt 0 -or $idx -ge $mons.Count -or $script:offScreens.ContainsKey($idx)) { return }
  $m = $mons[$idx]; $sc = Get-MonitorScreen $m
  $script:offScreens[$idx] = @{ Kind = 'ddc'; Bounds = $(if ($sc) { $sc.Bounds } else { $null }); Pos = [System.Windows.Forms.Cursor]::Position; At = Get-Date; Form = $null }
  $name = Get-MonitorLabel $m $idx
  if ([Ddc]::PowerUnsupported($idx)) { Show-BlackScreen $idx; Write-Log "screen power: $name -> off (black screen)" }
  else { [Ddc]::WantPower($idx, $false); Write-Log "screen power: $name -> off" }
  $script:allOffTick = if ($script:offScreens.Count -ge $mons.Count) { [Pwr]::Now() } else { $null }
  $wakeTimer.Start()
}
function Show-BlackScreen([int]$idx) {
  $en = $script:offScreens[$idx]
  if (-not $en -or -not $en.Bounds -or $en.Form) { return }
  $en.Kind = 'black'
  $f = New-Object System.Windows.Forms.Form
  $f.FormBorderStyle = 'None'; $f.BackColor = [System.Drawing.Color]::Black; $f.StartPosition = 'Manual'
  $f.ShowInTaskbar = $false; $f.TopMost = $true; $f.Tag = $idx; $f.Bounds = $en.Bounds
  $f.add_MouseDown({ param($snd, $e) Set-ScreenOn ([int]$snd.Tag) })
  $f.Show(); $f.Bounds = $en.Bounds
  $en.Form = $f
}
function Set-ScreenOn([int]$idx) {
  $en = $script:offScreens[$idx]
  if (-not $en) { return }
  $script:offScreens.Remove($idx)
  if ($en.Form) { try { $en.Form.Close(); $en.Form.Dispose() } catch {} }
  if ($en.Kind -eq 'ddc') { [Ddc]::WantPower($idx, $true) }
  $mons = [Ddc]::Monitors
  $name = if ($idx -lt $mons.Count) { Get-MonitorLabel $mons[$idx] $idx } else { "monitor $idx" }
  Write-Log "screen power: $name -> on"
  $script:allOffTick = $null
  if ($script:offScreens.Count -eq 0) { $wakeTimer.Stop() }
}
$wakeTimer.add_Tick({
  foreach ($i in [Ddc]::TakeFallbacks()) {
    if ($script:offScreens.ContainsKey($i) -and $script:offScreens[$i].Kind -eq 'ddc') { Show-BlackScreen $i }
  }
  if ($script:offScreens.Count -eq 0) { $wakeTimer.Stop(); return }
  $pos = [System.Windows.Forms.Cursor]::Position
  foreach ($k in @($script:offScreens.Keys)) {
    $en = $script:offScreens[$k]
    if (-not $en.Bounds -or ((Get-Date) - $en.At).TotalMilliseconds -lt 1200) { continue }
    if ($en.Bounds.Contains($pos) -and ($pos.X -ne $en.Pos.X -or $pos.Y -ne $en.Pos.Y)) { Set-ScreenOn $k }
  }
})
function Set-AllBrightness([int]$pct) {
  [Ddc]::WantAll($pct)
  $script:brightTouched = Get-Date
  $script:brightSync = $true
  foreach ($r in $script:ddcRows) { if ($r.Track.Enabled) { $r.Track.Value = $pct; $r.Val.Text = "$pct" } }
  $script:brightSync = $false
  Write-Log "brightness -> $pct%"
}

# ---------- ROUTINES ----------
$pgRoutines = New-Page 'routines'
$gridRoutines = New-Grid $pgRoutines 2 1
$gridRoutines.ColumnStyles[0].Width = 38; $gridRoutines.ColumnStyles[1].Width = 62

$cardRList = New-Card
Add-CardTitle $cardRList 'Your routines' 'Click one to edit it'
$flowRList = New-Object System.Windows.Forms.FlowLayoutPanel
$flowRList.BackColor = $TH.Card; $flowRList.AutoScroll = $true; $flowRList.FlowDirection = 'TopDown'; $flowRList.WrapContents = $false
[void](Place $cardRList $flowRList 20 78 240 300)
$btnRNew = Place $cardRList (New-Button '+ New routine' 'accent' { Edit-Routine -1 }) 22 400 160 40
$cardRList.add_Resize({
  $flowRList.Size = New-Object System.Drawing.Size(($cardRList.Width - 38), ([math]::Max(60, $cardRList.Height - 78 - 70)))
  $btnRNew.Top = $cardRList.Height - 60
  foreach ($c in $flowRList.Controls) { if ($c -is [System.Windows.Forms.Button]) { $c.Width = $flowRList.Width - 24 } }
})
$gridRoutines.Controls.Add($cardRList, 0, 0)

$cardREdit = New-Card
$lblREditTitle = Place $cardREdit (New-Label 'New routine' $F.Title $TH.Text) 22 18
[void](Place $cardREdit (New-Label 'Name' $F.Small $TH.Muted) 23 58)
$wrapRName = New-RoundText 260
$txtRName = $wrapRName.Tag
[void](Place $cardREdit $wrapRName 22 78)

[void](Place $cardREdit (New-Label 'Screen' $F.Small $TH.Muted) 23 122)
$segRScreen = Place $cardREdit (New-Segment @(@('none', 'Leave on'), @('now', 'Off now'), @('in', 'Off in...')) 'none' { Update-REditor } 260) 22 142
$stpRScreen = Place $cardREdit (New-Stepper 5 720 15 5 { param($v) Format-Mins $v } $null 130) 292 142

[void](Place $cardREdit (New-Label 'Sleep' $F.Small $TH.Muted) 23 192)
$segRSleep = Place $cardREdit (New-Segment @(@('none', 'Stay awake'), @('now', 'Sleep now'), @('in', 'Sleep in...')) 'none' { Update-REditor } 260) 22 212
$stpRSleep = Place $cardREdit (New-Stepper 5 720 60 5 { param($v) Format-Mins $v } $null 130) 292 212

[void](Place $cardREdit (New-Label 'Monitor brightness' $F.Small $TH.Muted) 23 262)
$segRBright = Place $cardREdit (New-Segment @(@('none', 'No change'), @('set', 'Set to...')) 'none' { Update-REditor } 260) 22 282
$stpRBright = Place $cardREdit (New-Stepper 0 100 50 5 { param($v) "$v%" } $null 130) 292 282

$lblRRing = Place $cardREdit (New-Label 'Monitor light ring' $F.Small $TH.Muted) 23 332
$segRRing = Place $cardREdit (New-Segment @(@('none', 'No change'), @('on', 'On'), @('off', 'Off')) 'none' $null 260) 22 352

$lblRLights = Place $cardREdit (New-Label 'Lights' $F.Small $TH.Muted) 23 402
$segRLights = Place $cardREdit (New-Segment @(@('none', 'No change'), @('off', 'Off'), @('color', 'Color')) 'none' { Update-REditor } 260) 22 422
$flowRColors = New-Object System.Windows.Forms.FlowLayoutPanel
$flowRColors.BackColor = $TH.Card; $flowRColors.AutoScroll = $true
[void](Place $cardREdit $flowRColors 22 470 400 80)

$btnRSave = Place $cardREdit (New-Button 'Save routine' 'accent' { Save-EditedRoutine }) 22 470 150 40
$btnRRun  = Place $cardREdit (New-Button 'Save and run' 'field' { Save-EditedRoutine; Invoke-Routine $script:routines[$script:editIdx] }) 180 470 130 40
$btnRDel  = Place $cardREdit (New-Button 'Delete' 'danger' {
  if ($script:editIdx -ge 0) { $script:routines.RemoveAt($script:editIdx); Save-Routines; Update-RoutineViews; Edit-Routine -1 }
}) 318 470 100 40
$cardREdit.add_Resize({
  foreach ($b in @($btnRSave, $btnRRun, $btnRDel)) { $b.Top = $cardREdit.Height - 62 }
  $flowRColors.Size = New-Object System.Drawing.Size(($cardREdit.Width - 44), ([math]::Max(50, $cardREdit.Height - $flowRColors.Top - 76)))
})
$gridRoutines.Controls.Add($cardREdit, 1, 0)

$script:editIdx = -1
$script:editHex = $cfg.LightColor
# Light ring and Lights rows only show on PCs that have them; the Lights row moves up to fill the gap
function Update-REditorLayout {
  $ringOk = [bool]$script:hasRing; $rgbOk = [bool]$script:hasRgb
  $lblRRing.Visible = $ringOk; $segRRing.Visible = $ringOk
  $lblRLights.Visible = $rgbOk; $segRLights.Visible = $rgbOk
  $y = 402 - $(if ($ringOk) { 0 } else { 70 })
  $lblRLights.Top = $y; $segRLights.Top = $y + 20; $flowRColors.Top = $y + 68
  $flowRColors.Height = [math]::Max(50, $cardREdit.Height - $flowRColors.Top - 76)
}
function Update-REditor {
  $stpRScreen.Visible = ($segRScreen.Tag.Value -eq 'in')
  $stpRSleep.Visible = ($segRSleep.Tag.Value -eq 'in')
  $stpRBright.Visible = ($segRBright.Tag.Value -eq 'set')
  $flowRColors.Visible = ($segRLights.Tag.Value -eq 'color' -and $script:hasRgb)
  $btnRDel.Visible = ($script:editIdx -ge 0)
  foreach ($ctl in $flowRColors.Controls) { $ctl.FlatAppearance.BorderColor = if ($ctl.Tag -eq $script:editHex) { $TH.Text } else { $TH.Card } }
}
function Edit-Routine([int]$idx) {
  $script:editIdx = $idx
  if ($idx -ge 0 -and $idx -lt $script:routines.Count) { $r = $script:routines[$idx]; $lblREditTitle.Text = 'Edit routine' }
  else {
    $script:editIdx = -1
    $r = @{ Name = ''; Screen = 'now'; ScreenMin = 15; Sleep = 'in'; SleepMin = 60; Lights = 'none'; LightsHex = $cfg.LightColor; Bright = 'none'; BrightPct = 50; Ring = 'none' }
    $lblREditTitle.Text = 'New routine'
  }
  $txtRName.Text = $r.Name
  Set-SegmentValue $segRScreen $r.Screen; Set-StepperValue $stpRScreen ([math]::Max(5, [int]$r.ScreenMin))
  Set-SegmentValue $segRSleep $r.Sleep;   Set-StepperValue $stpRSleep ([math]::Max(5, [int]$r.SleepMin))
  Set-SegmentValue $segRBright $(if ($r.Bright) { $r.Bright } else { 'none' }); Set-StepperValue $stpRBright ([int]$r.BrightPct)
  Set-SegmentValue $segRRing $(if ($r.Ring) { $r.Ring } else { 'none' })
  Set-SegmentValue $segRLights $r.Lights
  $script:editHex = if ($r.LightsHex) { $r.LightsHex } else { $cfg.LightColor }
  $flowRColors.Controls.Clear()
  foreach ($p in $script:presets) {
    $flowRColors.Controls.Add((New-ColorTile $p.Hex $p.Name 64 48 { param($s, $e) $script:editHex = $s.Tag; Update-REditor }))
  }
  Update-REditor
}
function Save-EditedRoutine {
  $name = $txtRName.Text.Trim()
  if (-not $name) { $name = 'Routine ' + ($script:routines.Count + 1); $txtRName.Text = $name }
  $r = @{
    Name = $name; Screen = $segRScreen.Tag.Value; ScreenMin = $stpRScreen.Tag.Value
    Sleep = $segRSleep.Tag.Value; SleepMin = $stpRSleep.Tag.Value; Lights = $segRLights.Tag.Value; LightsHex = $script:editHex
    Bright = $segRBright.Tag.Value; BrightPct = $stpRBright.Tag.Value; Ring = $segRRing.Tag.Value
  }
  if ($script:editIdx -ge 0) { $script:routines[$script:editIdx] = $r }
  else { [void]$script:routines.Add($r); $script:editIdx = $script:routines.Count - 1 }
  $lblREditTitle.Text = 'Edit routine'
  Save-Routines
  Update-RoutineViews
  Update-REditor
}
function Get-RoutineSummary($r) {
  $parts = @()
  switch ($r.Screen) { 'now' { $parts += 'Screen off now' } 'in' { $parts += "Screen off in $(Format-Mins $r.ScreenMin)" } }
  switch ($r.Sleep)  { 'now' { $parts += 'Sleep now' } 'in' { $parts += "Sleep in $(Format-Mins $r.SleepMin)" } }
  if ($r.Bright -eq 'set') { $parts += "Brightness $($r.BrightPct)%" }
  if ($r.Ring -in @('on', 'off')) { $parts += "Ring $($r.Ring)" }
  switch ($r.Lights) { 'off' { $parts += 'Lights off' } 'color' { $parts += "Lights #$($r.LightsHex)" } }
  if (-not $parts) { return 'Does nothing yet' }
  return ($parts -join '  -  ')
}
function Invoke-Routine($r) {
  if (-not $r) { return }
  Write-Log "routine: $($r.Name)"
  if ($r.Lights -eq 'color') { Set-Selection $r.LightsHex; $cfg.LightColor = $r.LightsHex; Save-Settings; Set-LightsOn }
  elseif ($r.Lights -eq 'off') { Set-LightsOff }
  if ($r.Bright -eq 'set') { Set-AllBrightness ([int]$r.BrightPct) }
  if ($r.Ring -in @('on', 'off')) { Set-Ring $r.Ring }
  if ($r.Screen -eq 'in') { $script:pendingOff = (Get-Date).AddMinutes([int]$r.ScreenMin) }
  if ($r.Sleep -eq 'in') { $script:pendingSleep = (Get-Date).AddMinutes([int]$r.SleepMin) }
  Save-Pending; Update-TimerDisplay
  # The monitor stops listening once it is off, so let the ring change land first
  if ($r.Ring -in @('on', 'off') -and ($r.Sleep -eq 'now' -or $r.Screen -eq 'now')) { [void][Ddc]::WaitRing(6000) }
  if ($r.Sleep -eq 'now') { Invoke-SleepNow; return }
  if ($r.Screen -eq 'now') { Start-Sleep -Milliseconds 600; Invoke-ScreenOff }
}
function New-RoutineButton($r, [int]$idx, [int]$w, [scriptblock]$action) {
  $b = New-Button '' 'field' $action
  $b.Tag = $idx; $b.Size = New-Object System.Drawing.Size(([math]::Max($w, 160)), 58); $b.TextAlign = 'MiddleLeft'
  $b.Padding = New-Object System.Windows.Forms.Padding(12, 0, 0, 0); $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
  $b.Text = "$($r.Name)`n$(Get-RoutineSummary $r)"
  $b.Radius = 14
  $b.Font = $F.Base
  return $b
}
function Update-RoutineViews {
  $flowRoutines.SuspendLayout(); $flowRoutines.Controls.Clear()
  for ($i = 0; $i -lt $script:routines.Count; $i++) {
    $b = New-RoutineButton $script:routines[$i] $i (Get-RoutineColWidth) { param($s, $e) Invoke-Routine $script:routines[[int]$s.Tag] }
    $b.FlatAppearance.BorderSize = 1; $b.FlatAppearance.BorderColor = $TH.Accent
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 8)
    $flowRoutines.Controls.Add($b)
  }
  if ($script:routines.Count -eq 0) { $flowRoutines.Controls.Add((New-Label 'No routines yet' $F.Small $TH.Dim)) }
  $flowRoutines.ResumeLayout()
  $flowRList.SuspendLayout(); $flowRList.Controls.Clear()
  for ($i = 0; $i -lt $script:routines.Count; $i++) {
    $flowRList.Controls.Add((New-RoutineButton $script:routines[$i] $i ($flowRList.Width - 24) { param($s, $e) Edit-Routine ([int]$s.Tag) }))
  }
  $flowRList.ResumeLayout()
  Update-TrayRoutines
}

# ---------- SETTINGS ----------
$pgSettings = New-Page 'settings'
$gridSettings = New-Grid $pgSettings 3 1
$gridSettings.ColumnStyles[0].Width = 30; $gridSettings.ColumnStyles[1].Width = 32; $gridSettings.ColumnStyles[2].Width = 38
function New-Toggle([string]$text, [bool]$on, [scriptblock]$onChange) {
  $cb = New-Object System.Windows.Forms.CheckBox
  $cb.Text = $text; $cb.Checked = $on; $cb.AutoSize = $true; $cb.ForeColor = $TH.Text; $cb.Font = $F.Bold
  $cb.FlatStyle = 'Flat'; $cb.FlatAppearance.BorderColor = $TH.Muted; $cb.FlatAppearance.CheckedBackColor = $TH.Accent; $cb.BackColor = $TH.Card
  if ($onChange) { $cb.add_CheckedChanged($onChange) }
  return $cb
}
$cardSched = New-Card
Add-CardTitle $cardSched 'Daily schedule' 'Runs every day at these times'
$tgOff = Place $cardSched (New-Toggle 'Turn screen off at' ([bool]$cfg.OffOn) { Save-FromControls }) 22 84
$stpOffAt = Place $cardSched (New-Stepper 0 1425 (ConvertTo-ClockMins $cfg.OffAt) 15 { param($v) Format-Clock $v } { Save-FromControls } 200) 22 114
$tgOn = Place $cardSched (New-Toggle 'Turn screen on at' ([bool]$cfg.OnOn) { Save-FromControls }) 22 172
$stpOnAt = Place $cardSched (New-Stepper 0 1425 (ConvertTo-ClockMins $cfg.OnAt) 15 { param($v) Format-Clock $v } { Save-FromControls } 200) 22 202
[void](Place $cardSched (New-Label "Turning the screen off also turns your lights off.`nThey come back when you move the mouse or type." $F.Small $TH.Muted) 23 262)
$gridSettings.Controls.Add($cardSched, 0, 0)

$cardApp = New-Card
Add-CardTitle $cardApp 'App' ''
$tgLights = Place $cardApp (New-Toggle 'Control RGB lights (OpenRGB)' ([bool]$cfg.LightsOn) { Save-FromControls }) 22 70
[void](Place $cardApp (New-Label 'OpenRGB location' $F.Small $TH.Muted) 23 112)
$wrapPath = New-RoundText 300
$txtPath = $wrapPath.Tag
$txtPath.Font = $F.Base
$txtPath.Text = $cfg.OpenRgbPath
$txtPath.add_TextChanged({ Save-FromControls })
[void](Place $cardApp $wrapPath 22 132)
$lblRgbState = Place $cardApp (New-Label '' $F.Small $TH.Muted) 23 176
$tgStart = Place $cardApp (New-Toggle 'Start with Windows' (Test-Path $startupLnk) { if (-not $script:loading) { Set-Startup $tgStart.Checked } }) 22 212
[void](Place $cardApp (New-Label "Closing the window keeps Control Station running in the tray.`nRight-click the tray icon to exit." $F.Small $TH.Muted) 23 252)
# Updates from GitHub releases
[void](Place $cardApp (New-Label 'Updates' $F.Title $TH.Text) 22 318)
$tgAutoUpd = Place $cardApp (New-Toggle 'Update automatically' ([bool]$cfg.AutoUpdate) { Save-FromControls }) 22 356
$lblUpd = Place $cardApp (New-Label "Build $AppVersion" $F.Small $TH.Muted) 23 392
$btnUpd = Place $cardApp (New-Button 'Check now' 'field' { Invoke-UpdateCheck -Manual }) 22 424 130 36
$cardApp.add_Resize({ $wrapPath.Width = [math]::Max(120, $cardApp.Width - 44) })
$gridSettings.Controls.Add($cardApp, 1, 0)

# Customize: the running list of what can be shown or hidden on Home and each tab.
# Need = hardware it depends on (ring = a library monitor with a light ring, rgb = OpenRGB, lights = either, multi = 2+ screens)
$script:custItems = @(
  @{ Key = 'home.ring';     Group = 'Home'; Name = 'Monitor light ring';      Def = $false; Need = 'ring' }
  @{ Key = 'home.lights';   Group = 'Home'; Name = 'Light presets';           Def = $false; Need = 'rgb' }
  @{ Key = 'home.master';   Group = 'Home'; Name = 'Master control';          Def = $true }
  @{ Key = 'home.both';     Group = 'Home'; Name = 'All screens row';         Def = $true;  Need = 'multi'; Sub = $true }
  @{ Key = 'home.volume';   Group = 'Home'; Name = 'Volume and app mixer';    Def = $true;  Sub = $true }
  @{ Key = 'home.monitors'; Group = 'Home'; Name = 'Monitors';                Def = $true }
  @{ Key = 'mon.desk';      Group = 'Home'; Name = 'Show desktop buttons';    Def = $true;  Sub = $true }
  @{ Key = 'mon.off';       Group = 'Home'; Name = 'Turn screen off buttons'; Def = $true;  Sub = $true }
  @{ Key = 'home.timers';   Group = 'Home'; Name = 'Screen and sleep timers'; Def = $true }
  @{ Key = 'home.routines'; Group = 'Home'; Name = 'Routines';                Def = $true }
  @{ Key = 'tab.displays';  Group = 'Tabs'; Name = 'Displays';                Def = $true }
  @{ Key = 'tab.lights';    Group = 'Tabs'; Name = 'Lights';                  Def = $true;  Need = 'lights' }
  @{ Key = 'tab.routines';  Group = 'Tabs'; Name = 'Routines';                Def = $true }
  @{ Key = 'lights.ring';   Group = 'Lights tab'; Name = 'Monitor light ring';     Def = $true; Need = 'ring' }
  @{ Key = 'lights.colors'; Group = 'Lights tab'; Name = 'RGB presets and colors'; Def = $true; Need = 'rgb' }
)
$script:custByKey = @{}
foreach ($it in $script:custItems) { $script:custByKey[$it.Key] = $it }
function Test-Need([string]$need) {
  switch ($need) {
    'ring'   { return [bool]$script:hasRing }
    'rgb'    { return [bool]$script:hasRgb }
    'lights' { return ([bool]$script:hasRing -or [bool]$script:hasRgb) }
    'multi'  { return ([System.Windows.Forms.Screen]::AllScreens.Count -gt 1) }
  }
  return $true
}
function Get-Show([string]$key) {
  if ($script:show.ContainsKey($key)) { return [bool]$script:show[$key] }
  $it = $script:custByKey[$key]
  return ($it -and [bool]$it.Def)
}
function Test-Item([string]$key) {
  $it = $script:custByKey[$key]
  if (-not $it) { return $true }
  return ((Get-Show $key) -and (Test-Need $it.Need))
}

$cardCust = New-Card
Add-CardTitle $cardCust 'Customize' "What shows on Home and each tab. Things this PC doesn't have stay hidden."
$flowCust = New-Object System.Windows.Forms.FlowLayoutPanel
$flowCust.BackColor = $TH.Card; $flowCust.AutoScroll = $true; $flowCust.FlowDirection = 'TopDown'; $flowCust.WrapContents = $false
[void](Place $cardCust $flowCust 20 76 400 400)
$cardCust.add_Resize({
  $flowCust.Size = New-Object System.Drawing.Size(($cardCust.Width - 38), ([math]::Max(60, $cardCust.Height - 90)))
  if ($script:featuresReady) { Update-CustRowWidths }
})
$gridSettings.Controls.Add($cardCust, 2, 0)
function Update-CustRowWidths {
  $w = [math]::Max(260, $flowCust.ClientSize.Width - 24)
  foreach ($row in $flowCust.Controls) {
    if (-not ($row -is [RoundPanel] -and $row.Tag -is [hashtable])) { continue }
    $row.Width = $w - $row.Tag.Indent
    $row.Tag.Btn.Left = $row.Width - $row.Tag.Btn.Width - 5
    if ($row.Tag.State) { $row.Tag.State.Left = $row.Tag.Btn.Left - $row.Tag.State.Width - 12 }
  }
}
function Show-Customize {
  $flowCust.SuspendLayout(); $flowCust.Controls.Clear()
  $group = ''
  foreach ($it in $script:custItems) {
    if ($it.Group -ne $group) {
      $group = $it.Group
      $h = New-Label $group $F.Bold $TH.Muted
      $h.Margin = New-Object System.Windows.Forms.Padding(2, $(if ($flowCust.Controls.Count) { 10 } else { 0 }), 0, 6)
      $flowCust.Controls.Add($h)
    }
    $indent = if ($it.Sub) { 28 } else { 0 }
    $row = New-Object RoundPanel
    $row.Radius = 12; $row.BackColor = $TH.Field
    $row.Size = New-Object System.Drawing.Size(400, 42); $row.Margin = New-Object System.Windows.Forms.Padding($indent, 0, 0, 5)
    $have = Test-Need $it.Need
    $on = Get-Show $it.Key
    [void](Place $row (New-Label $it.Name $F.Base $(if ($have) { $TH.Text } else { $TH.Dim })) 14 10)
    $state = $null
    if (-not $have) { $state = New-Label 'Not on this PC' $F.Small $TH.Dim; $state.Top = 12; $row.Controls.Add($state) }
    $b = New-Button $(if ($on) { 'Shown' } else { 'Hidden' }) $(if ($on) { 'accent' } else { 'field' }) {
      param($snd, $e)
      $k = [string]$snd.Tag
      $script:show[$k] = -not (Get-Show $k)
      $cfg.Show = $script:show
      Save-Settings
      Write-Log "customize: $k -> $(if ($script:show[$k]) { 'shown' } else { 'hidden' })"
      Update-Features
    }
    $b.Tag = $it.Key; $b.Size = New-Object System.Drawing.Size(96, 32); $b.Radius = 9; $b.Font = $F.Small
    $row.Controls.Add($b)
    $row.Tag = @{ Btn = $b; State = $state; Indent = $indent }
    $flowCust.Controls.Add($row)
  }
  $flowCust.ResumeLayout()
  Update-CustRowWidths
}

function Save-FromControls {
  if ($script:loading) { return }
  $cfg.ScreenH = $script:scr.H.Tag.Value; $cfg.ScreenM = $script:scr.M.Tag.Value
  $cfg.SleepH  = $script:slp.H.Tag.Value; $cfg.SleepM  = $script:slp.M.Tag.Value
  $cfg.OffOn = $tgOff.Checked; $cfg.OffAt = ([datetime]::Today.AddMinutes($stpOffAt.Tag.Value)).ToString('HH:mm', $inv)
  $cfg.OnOn  = $tgOn.Checked;  $cfg.OnAt  = ([datetime]::Today.AddMinutes($stpOnAt.Tag.Value)).ToString('HH:mm', $inv)
  $cfg.LightsOn = $tgLights.Checked
  $cfg.OpenRgbPath = $txtPath.Text.Trim('"', ' ')
  $cfg.AutoUpdate = $tgAutoUpd.Checked
  Save-Settings
  if ((Test-Rgb) -ne $script:hasRgb) { Update-Features }
}

# ---------- Features: show only what this PC has, plus what's turned on in Customize ----------
# Home rows, top to bottom. New Home items go above the existing cards.
function Get-HomeRows {
  $rows = @()
  if (Test-Item 'home.ring') { $rows += @{ Ctl = $cardHomeRing; H = 96 } }
  if (Test-Item 'home.lights') { $rows += @{ Ctl = $cardLights; H = 300 } }
  $mrows = @(@('home.both', 'home.volume') | Where-Object { Test-Item $_ }).Count
  if ((Test-Item 'home.master') -and $mrows -gt 0) {
    $mix = if ($script:mixOpen -and (Test-Item 'home.volume')) { $pnlMixer.Height } else { 0 }
    $rows += @{ Ctl = $cardHomeAll; H = 88 + 52 * $mrows + $mix }
  }
  if (Test-Item 'home.monitors') { $rows += @{ Ctl = $cardHomeBright; H = 80 + 52 * [math]::Max(1, ([Ddc]::Monitors).Count) } }
  if (Test-Item 'home.timers') { $rows += @{ Ctl = $cardTimers; H = 146 } }
  if (Test-Item 'home.routines') { $rows += @{ Ctl = $cardRoutines; H = -1 } }
  return ,$rows
}
$script:homeSig = ''
function Update-HomeLayout {
  $rows = Get-HomeRows
  $sig = ($rows | ForEach-Object { $_.Ctl.GetHashCode() }) -join ','
  if ($sig -ne $script:homeSig) {
    $script:homeSig = $sig
    $gridHome.SuspendLayout()
    $gridHome.Controls.Clear(); $gridHome.RowStyles.Clear()
    $fill = @($rows | Where-Object { $_.H -lt 0 }).Count -gt 0
    $gridHome.RowCount = $rows.Count + $(if ($fill) { 0 } else { 1 })
    for ($i = 0; $i -lt $rows.Count; $i++) {
      $r = $rows[$i]
      if ($r.H -lt 0) { [void]$gridHome.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100))) }
      else { [void]$gridHome.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', $r.H))) }
      $gridHome.Controls.Add($r.Ctl, 0, $i)
      $gridHome.SetColumnSpan($r.Ctl, 2)
    }
    if (-not $fill) { [void]$gridHome.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100))) }
    $gridHome.ResumeLayout()
  } else {
    for ($i = 0; $i -lt $rows.Count; $i++) { if ($rows[$i].H -ge 0) { $gridHome.RowStyles[$i].Height = $rows[$i].H } }
  }
}
$script:curPage = 'home'
function Update-Nav {
  $y = 14
  foreach ($k in @('home', 'displays', 'lights', 'routines', 'settings')) {
    $vis = if ($script:custByKey.ContainsKey("tab.$k")) { [bool](Test-Item "tab.$k") } else { $true }
    $b = $script:navButtons[$k]
    $b.Visible = $vis
    if ($vis) { $b.Top = $y; $y += 50 }
  }
  if (-not $script:navButtons[$script:curPage].Visible) { Show-Page 'home' }
}
function Update-LightsPage {
  $ring = [bool](Test-Item 'lights.ring'); $rgb = [bool](Test-Item 'lights.colors')
  $cardRing.Visible = $ring
  $gridLights.RowStyles[0].Height = if ($ring) { 96 } else { 0 }
  $cardPresets.Visible = $rgb; $cardCustom.Visible = $rgb
}
function Update-Features {
  $script:hasRgb = Test-Rgb
  Update-Nav
  Update-HomeLayout
  Update-LightsPage
  Update-REditorLayout
  Update-REditor
  $lightsChip.Visible = $script:hasRgb; $lblLightsState.Visible = $script:hasRgb
  $miLOn.Visible = $script:hasRgb; $miLOff.Visible = $script:hasRgb
  $btnHomeDisplays.Visible = [bool](Test-Item 'tab.displays')
  $lblRgbState.Text = if ($script:hasRgb) { 'OpenRGB found: Lights are on' } elseif (-not $cfg.LightsOn) { 'Lights are turned off' } else { 'OpenRGB not found on this PC, so Lights are hidden' }
  # Rebuild the monitor rows on the next tick (buttons, all-screens row, volume)
  $script:ddcKeys = ''; $script:ddcVer = -1
  Show-Customize
}

# ---------- Updates (GitHub) ----------
# version.txt on the repo's main branch is checked a couple of minutes after start and every 6 hours. A higher build is downloaded,
# checked that it parses, the old copy goes to backup\, and the app restarts itself on the new file (Restart-IfUpdated).
$script:updJob = $null
$script:nextUpdCheck = (Get-Date).AddMinutes(2)
function Invoke-UpdateCheck([switch]$Manual) {
  if (-not $UpdateRepo) { $lblUpd.Text = "Build $AppVersion  -  updates aren't set up yet"; return }
  if (-not $Manual -and -not $cfg.AutoUpdate) { return }
  if ($script:updJob) { return }
  $lblUpd.Text = "Build $AppVersion  -  checking for updates..."
  $ps = [PowerShell]::Create()
  [void]$ps.AddScript({
    param($repo, $ver, $dir)
    try {
      [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
      $h = @{ 'User-Agent' = 'ControlStation-Updater' }
      # Read files at main's newest commit: plain raw links to main can be up to 5 minutes stale
      $sha = ''
      try {
        $c = (Invoke-WebRequest -UseBasicParsing -Uri "https://api.github.com/repos/$repo/commits/main" -Headers @{ 'User-Agent' = 'ControlStation-Updater'; Accept = 'application/vnd.github.sha' } -TimeoutSec 20).Content
        if ($c -is [byte[]]) { $c = [Text.Encoding]::ASCII.GetString($c) }   # Windows PowerShell hands this answer back as bytes
        $sha = ([string]$c).Trim()
      } catch {}
      if ($sha -notmatch '^[0-9a-f]{40}$') { $sha = 'main' }
      $base = "https://raw.githubusercontent.com/$repo/$sha"
      $txt = (Invoke-WebRequest -UseBasicParsing -Uri "$base/version.txt?t=$([DateTime]::UtcNow.Ticks)" -Headers $h -TimeoutSec 20).Content
      if ($txt -is [byte[]]) { $txt = [Text.Encoding]::ASCII.GetString($txt) }
      $txt = [string]$txt
      if ($txt.Trim() -notmatch '^(\d+)$') { return "ERR|version.txt on GitHub has no build number" }
      $new = [int]$Matches[1]
      if ($new -le $ver) { return "OK|Up to date" }
      $tmp = Join-Path $env:TEMP "ControlStation-update-$new"
      New-Item -ItemType Directory -Force -Path $tmp | Out-Null
      foreach ($f in @('SleepTimer.ps1', 'ControlStation.ico', 'logo-cs.png')) {
        Invoke-WebRequest -UseBasicParsing -Uri "$base/$f" -OutFile (Join-Path $tmp $f) -Headers $h -TimeoutSec 60
      }
      # Must parse cleanly and carry the build number it claims (guards against a half-updated download)
      if ((Get-Content -Raw -LiteralPath (Join-Path $tmp 'SleepTimer.ps1')) -notmatch "(?m)^\`$AppVersion = $new\b") { return "ERR|Build $new download didn't match, kept build $ver" }
      $errs = $null
      [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $tmp 'SleepTimer.ps1'), [ref]$null, [ref]$errs)
      if ($errs -and $errs.Count) { return "ERR|Build $new didn't pass its check, kept build $ver ($($errs[0].Message))" }
      $bk = Join-Path $dir 'backup'
      New-Item -ItemType Directory -Force -Path $bk | Out-Null
      Copy-Item -LiteralPath (Join-Path $dir 'SleepTimer.ps1') -Destination (Join-Path $bk "SleepTimer.build$ver.ps1") -Force
      # The icon and logo are locked while the app runs: only add them if they're missing
      foreach ($f in @('ControlStation.ico', 'logo-cs.png')) { if (-not (Test-Path -LiteralPath (Join-Path $dir $f))) { Copy-Item -LiteralPath (Join-Path $tmp $f) -Destination (Join-Path $dir $f) -Force } }
      Copy-Item -LiteralPath (Join-Path $tmp 'SleepTimer.ps1') -Destination (Join-Path $dir 'SleepTimer.ps1') -Force
      return "NEW|Installed build $new, restarting..."
    } catch { return "ERR|Couldn't check for updates: $($_.Exception.Message)" }
  }).AddArgument($UpdateRepo).AddArgument($AppVersion).AddArgument($PSScriptRoot)
  $script:updJob = @{ PS = $ps; Handle = $ps.BeginInvoke(); Manual = [bool]$Manual }
}
function Receive-UpdateCheck {
  if (-not $script:updJob -or -not $script:updJob.Handle.IsCompleted) { return }
  $res = 'ERR|no answer'
  try { $out = $script:updJob.PS.EndInvoke($script:updJob.Handle); if ($out.Count) { $res = [string]$out[$out.Count - 1] } } catch { $res = "ERR|$($_.Exception.Message)" }
  try { $script:updJob.PS.Dispose() } catch {}
  $script:updJob = $null
  $kind, $msg = $res.Split('|', 2)
  $lblUpd.Text = "Build $AppVersion  -  $msg  ($((Get-Date).ToString('h:mm tt', $inv)))"
  if ($kind -ne 'OK') { Write-Log "update: $msg" }
}

# ---------- Page switching / full screen ----------
function Show-Page([string]$key) {
  $script:curPage = $key
  foreach ($k in @($script:pages.Keys)) { $script:pages[$k].Visible = ($k -eq $key) }
  foreach ($k in @($script:navButtons.Keys)) {
    $b = $script:navButtons[$k]
    if ($k -eq $key) { $b.BackColor = $TH.Field; $b.ForeColor = $TH.Accent; $b.FlatAppearance.MouseOverBackColor = $TH.Field }
    else { $b.BackColor = $TH.Nav; $b.ForeColor = $TH.Muted; $b.FlatAppearance.MouseOverBackColor = $TH.Field }
  }
  if ($key -eq 'lights') { Show-Presets; Set-Selection $cfg.LightColor '' }
  if ($key -eq 'displays' -and -not [Ddc]::Busy) { [Ddc]::Rescan(); if ($script:featuresReady) { Show-Library } }
}
$script:isFull = $false
# Full screen = no border, filling the screen's work area, so the taskbar stays reachable.
# With an auto-hiding taskbar the work area is the whole screen; leave 2 px at the bottom so Windows
# doesn't treat it as a full-screen app and the taskbar still pops up.
function Set-FullBounds {
  $sc = [System.Windows.Forms.Screen]::FromControl($form)
  $wa = $sc.WorkingArea
  if ($wa.Height -ge $sc.Bounds.Height) { $wa = New-Object System.Drawing.Rectangle($wa.X, $wa.Y, $wa.Width, ($wa.Height - 2)) }
  $form.Bounds = $wa
}
function Switch-FullScreen {
  if (-not $script:isFull) {
    $script:restoreBounds = $form.Bounds
    $script:restoreState = $form.WindowState
    $form.FormBorderStyle = 'None'; $form.WindowState = 'Normal'
    $script:fullMin = $form.MinimumSize; $form.MinimumSize = New-Object System.Drawing.Size(0, 0)
    Set-FullBounds
    $btnFull.Text = 'Exit full screen'; $script:isFull = $true
  } else {
    $form.FormBorderStyle = 'Sizable'; $form.WindowState = 'Normal'
    if ($script:fullMin) { $form.MinimumSize = $script:fullMin }
    if ($script:restoreBounds) { $form.Bounds = $script:restoreBounds }
    if ($script:restoreState -eq 'Maximized') { $form.WindowState = 'Maximized' }
    $btnFull.Text = 'Full screen'; $script:isFull = $false
    try { [Pwr]::DarkTitleBar($form.Handle) } catch {}
  }
}
$form.add_KeyDown({
  param($s, $e)
  if ($e.KeyCode -eq 'F11') { Switch-FullScreen; $e.Handled = $true }
  elseif ($e.KeyCode -eq 'Escape' -and $script:isFull) { Switch-FullScreen; $e.Handled = $true }
})
# Opens full screen by default (F11 / Esc / the header button still switch back to a window)
# ...on the second (non-main) monitor when there is one
$form.add_Shown({
  # Small screens (laptops): the minimum and default window size can't be bigger than the screen
  $wa0 = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  $form.MinimumSize = New-Object System.Drawing.Size(([math]::Min($form.MinimumSize.Width, $wa0.Width - 40)), ([math]::Min($form.MinimumSize.Height, $wa0.Height - 40)))
  if ($form.Width -gt $wa0.Width -or $form.Height -gt $wa0.Height) { $form.Size = New-Object System.Drawing.Size(([math]::Min($form.Width, $wa0.Width)), ([math]::Min($form.Height, $wa0.Height))) }
  $sec = @([System.Windows.Forms.Screen]::AllScreens | Where-Object { -not $_.Primary }) | Select-Object -First 1
  if ($sec) {
    $wa = $sec.WorkingArea
    $form.Location = New-Object System.Drawing.Point(([int]($wa.X + [math]::Max(0, ($wa.Width - $form.Width) / 2))), ([int]($wa.Y + [math]::Max(0, ($wa.Height - $form.Height) / 2))))
  }
  if (-not $script:isFull) { Switch-FullScreen }
})
$form.add_ResizeEnd({
  if (-not $script:isFull -and $form.WindowState -eq 'Normal') { $cfg.WinW = $form.ClientSize.Width; $cfg.WinH = $form.ClientSize.Height; Save-Settings }
})

# ---------- Timers ----------
function Switch-OffTimer {
  if ($script:pendingOff) { $script:pendingOff = $null }
  else {
    $mins = $script:scr.H.Tag.Value * 60 + $script:scr.M.Tag.Value
    if ($mins -lt 1) { $mins = 1 }
    $script:pendingOff = (Get-Date).AddMinutes($mins)
  }
  Save-Pending; Update-TimerDisplay
}
function Switch-SleepTimer {
  if ($script:pendingSleep) { $script:pendingSleep = $null }
  else {
    $mins = $script:slp.H.Tag.Value * 60 + $script:slp.M.Tag.Value
    if ($mins -lt 1) { $mins = 1 }
    $script:pendingSleep = (Get-Date).AddMinutes($mins)
  }
  Save-Pending; Update-TimerDisplay
}
function Set-TimerCard($tc, $when, [string]$runningText) {
  if ($when) {
    $tc.Big.Text = Format-Left $when; $tc.Big.ForeColor = $TH.Accent
    $tc.Sub.Text = "$runningText at $($when.ToString('h:mm tt', $inv))"
    if ($tc.Start.Text -ne 'Cancel') { $tc.Start.Text = 'Cancel'; Set-ButtonKind $tc.Start 'field' }
  } else {
    $tc.Big.Text = '0:00'; $tc.Big.ForeColor = $TH.Dim
    $tc.Sub.Text = 'No timer running'
    if ($tc.Start.Text -ne 'Start timer') { $tc.Start.Text = 'Start timer'; Set-ButtonKind $tc.Start 'accent' }
  }
}
function Update-TimerDisplay {
  Set-TimerCard $script:scr $script:pendingOff 'Screen turns off'
  Set-TimerCard $script:slp $script:pendingSleep 'PC sleeps'
  $tip = @()
  if ($script:pendingOff) { $tip += "Screen off $(Format-Left $script:pendingOff)" }
  if ($script:pendingSleep) { $tip += "Sleep $(Format-Left $script:pendingSleep)" }
  $t = if ($tip.Count) { $tip -join ' | ' } else { $AppName }
  if ($t.Length -gt 63) { $t = $t.Substring(0, 63) }
  if ($trayIcon) { $trayIcon.Text = $t }
}
function Update-LightsStatus {
  if (-not $lightsChip) { return }
  if ($script:lightsAreOff) { $lightsChip.BackColor = $TH.Field; $lblLightsState.Text = 'Lights off' }
  else { $lightsChip.BackColor = ConvertTo-Color $cfg.LightColor; $lblLightsState.Text = "Lights  #$($cfg.LightColor)" }
  Update-HeaderLayout
  Update-TileOutlines
}

# ---------- Auto-update ----------
function Restart-IfUpdated {
  try { $stamp = (Get-Item -LiteralPath $PSCommandPath).LastWriteTimeUtc } catch { return }
  if ($stamp -eq $script:myStamp) { return }
  if (((Get-Date).ToUniversalTime() - $stamp).TotalSeconds -lt 3) { return }
  $script:myStamp = $stamp
  Save-Pending
  $args2 = '--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '"'
  if (-not $form.Visible) { $args2 += ' -Tray' }
  $script:quitting = $true
  $trayIcon.Visible = $false
  $trayIcon.Dispose()
  try { $script:mutex.ReleaseMutex(); $script:mutex.Dispose() } catch {}
  Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\conhost.exe') -ArgumentList $args2 -WindowStyle Hidden
  [System.Windows.Forms.Application]::Exit()
}

# ---------- Tray ----------
$trayIcon = New-Object System.Windows.Forms.NotifyIcon
$trayIcon.Icon = if (Test-Path $icoPath) { New-Object System.Drawing.Icon($icoPath, 16, 16) } else { [System.Drawing.SystemIcons]::Information }
$trayIcon.Text = $AppName
$trayIcon.Visible = $true
function Show-Main {
  $form.Show()
  if ($form.WindowState -eq 'Minimized') { $form.WindowState = 'Normal'; if ($script:isFull) { Set-FullBounds } }
  $form.TopMost = $true; $form.Activate(); $form.TopMost = $false
}
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$menu.ShowImageMargin = $false
[void]$menu.Items.Add('Open', $null, { Show-Main })
$miRoutines = New-Object System.Windows.Forms.ToolStripMenuItem('Routines')
[void]$menu.Items.Add($miRoutines)
[void]$menu.Items.Add('Screen off now', $null, { Invoke-ScreenOff })
[void]$menu.Items.Add('Sleep now', $null, { Invoke-SleepNow })
$miBright = New-Object System.Windows.Forms.ToolStripMenuItem('Brightness')
[void]$menu.Items.Add($miBright)
$miLOn = $menu.Items.Add('Lights on', $null, { Set-LightsOn })
$miLOff = $menu.Items.Add('Lights off', $null, { Set-LightsOff })
[void]$menu.Items.Add('Cancel timers', $null, { $script:pendingOff = $null; $script:pendingSleep = $null; Save-Pending; Update-TimerDisplay })
[void]$menu.Items.Add('Exit', $null, {
  $script:quitting = $true
  $trayIcon.Visible = $false
  $trayIcon.Dispose()
  [System.Windows.Forms.Application]::Exit()
})
$trayIcon.ContextMenuStrip = $menu
$trayIcon.add_DoubleClick({ Show-Main })
function Update-TrayRoutines {
  $miRoutines.DropDownItems.Clear()
  for ($i = 0; $i -lt $script:routines.Count; $i++) {
    $mi = New-Object System.Windows.Forms.ToolStripMenuItem($script:routines[$i].Name)
    $mi.Tag = $i
    $mi.add_Click({ param($s, $e) Invoke-Routine $script:routines[[int]$s.Tag] })
    [void]$miRoutines.DropDownItems.Add($mi)
  }
  $miRoutines.Enabled = ($script:routines.Count -gt 0)
}

function Update-TrayBrightness {
  $miBright.DropDownItems.Clear()
  foreach ($pct in @(0, 25, 50, 75, 100)) {
    $mi = New-Object System.Windows.Forms.ToolStripMenuItem("All monitors $pct%")
    $mi.Tag = $pct
    $mi.add_Click({ param($s, $e) Set-AllBrightness ([int]$s.Tag) })
    [void]$miBright.DropDownItems.Add($mi)
  }
  $miBright.Enabled = (@([Ddc]::Monitors | Where-Object { $_.Ok }).Count -gt 0)
}

$script:quitting = $false
$form.add_FormClosing({
  param($s, $e)
  if (-not $script:quitting) { $e.Cancel = $true; $form.Hide() }
})

# ---------- Start ----------
Show-Presets
Update-RoutineViews
Edit-Routine -1
Show-Page 'home'
Update-TrayBrightness
Update-MonitorModels
[Ddc]::Start()
Update-Features
Show-Library
$script:featuresReady = $true
$script:loading = $false
Update-TimerDisplay
Update-LightsStatus

$script:tickCount = 0
$mainTimer = New-Object System.Windows.Forms.Timer
$mainTimer.Interval = 1000
$mainTimer.add_Tick({
  if ($script:showEvt.WaitOne(0)) { Show-Main }
  if ($script:pendingOff -and (Get-Date) -ge $script:pendingOff) {
    $script:pendingOff = $null; Save-Pending
    Invoke-ScreenOff
  }
  if ($script:pendingSleep -and (Get-Date) -ge $script:pendingSleep) {
    $script:pendingSleep = $null; Save-Pending
    Update-TimerDisplay
    Invoke-SleepNow
  }
  Update-TimerDisplay
  Update-Displays
  if (((Get-Date) - $script:volTouched).TotalSeconds -gt 2) { Update-VolumeView }
  if ($script:mixOpen) { $script:mixTick++; if ($script:mixTick -ge 2) { $script:mixTick = 0; Update-Mixer } }
  Receive-UpdateCheck
  if ((Get-Date) -ge $script:nextUpdCheck) { $script:nextUpdCheck = (Get-Date).AddHours(6); Invoke-UpdateCheck }
  $script:autoTick++; if ($script:autoTick -ge 2) { $script:autoTick = 0; Invoke-AutoUnmute }
  foreach ($ln in [Ddc]::TakeLog()) { Write-Log $ln }
  if ($script:rgbProc -and $script:rgbProc.HasExited -and $script:rgbStart) {
    Write-Log ("OpenRGB finished in ~{0}s" -f [math]::Round(((Get-Date) - $script:rgbStart).TotalSeconds))
    $script:rgbStart = $null
  }
  if ($script:lightsAutoOff -and [Pwr]::InputSince($script:offTick, 1500)) { Set-LightsOn }
  if ($script:allOffTick -and [Pwr]::InputSince($script:allOffTick, 2500)) {
    # every screen was off: any key or mouse input brings them all back
    Write-Log 'screen power: input while every screen was off'
    foreach ($k in @($script:offScreens.Keys)) { Set-ScreenOn $k }
  }
  $script:tickCount++
  if ($script:tickCount -ge 10) {
    $script:tickCount = 0
    Write-ErrLog
    Restart-IfUpdated
    if ($cfg.OffOn -and (Test-Due $cfg.OffAt 'Off')) { Invoke-ScreenOff }
    if ($cfg.OnOn  -and (Test-Due $cfg.OnAt 'On'))   { Invoke-ScreenOn }
  }
})
$mainTimer.Start()

Write-ErrLog
if (-not $Tray) { Show-Main }
[System.Windows.Forms.Application]::Run()
