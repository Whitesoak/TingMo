using System.Numerics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Windows.UI.Composition;
using Windows.UI.Composition.Desktop;
using WinRT;

namespace TingMo;

// WPF draws the letters in its own per-pixel transparent window. The system
// samples the desktop in a second, non-activating surface immediately below
// it, so frost can never blur text, receive clicks or fade the controls.
internal sealed class GlassBackdrop : IDisposable
{
    private readonly Window panel;
    private nint surface;
    private nint dispatcher;
    private Compositor? compositor;
    private DesktopWindowTarget? target;
    private SpriteVisual? visual;
    private CompositionRoundedRectangleGeometry? corners;
    private CompositionBackdropBrush? brush;
    private CompositionGeometricClip? clip;
    private float frost;
    internal bool Active => visual != null && surface != 0 && frost > 0 && Available;

    internal bool Available { get; private set; } =
        OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000) && !SystemParameters.HighContrast;

    public GlassBackdrop(Window panel)
    {
        this.panel = panel;
        panel.IsVisibleChanged += (_, _) => Update();
        panel.LocationChanged += (_, _) => Update();
        panel.SizeChanged += (_, _) => Update();
        panel.DpiChanged += (_, _) => Update();
        panel.Closed += (_, _) => Dispose();
    }

    private void Create()
    {
        const int useHostBackdropBrush = 17;
        const uint noActivate = 0x08000000, toolWindow = 0x80, transparent = 0x20,
            noRedirectionBitmap = 0x00200000, topmost = 8, popup = 0x80000000;
        surface = CreateWindowExW(noActivate | toolWindow | transparent | noRedirectionBitmap | topmost,
            "STATIC", "", popup, 0, 0, 0, 0, 0, 0, 0, 0);
        if (surface == 0) throw new InvalidOperationException("无法创建磨砂背景");
        int enabled = 1;
        Marshal.ThrowExceptionForHR(DwmSetWindowAttribute(surface, useHostBackdropBrush, ref enabled, sizeof(int)));
        if (Windows.System.DispatcherQueue.GetForCurrentThread() == null) {
            var options = new QueueOptions { Size = 12, ThreadType = 2, ApartmentType = 2 };
            Marshal.ThrowExceptionForHR(CreateDispatcherQueueController(options, out dispatcher));
        }
        compositor = new Compositor();
        var interop = compositor.As<IDesktopInterop>();
        interop.CreateDesktopWindowTarget(surface, false, out nint raw);
        try { target = DesktopWindowTarget.FromAbi(raw); }
        finally { if (raw != 0) Marshal.Release(raw); }
        if (target == null) throw new InvalidOperationException("无法设置磨砂背景");
        visual = compositor.CreateSpriteVisual();
        corners = compositor.CreateRoundedRectangleGeometry();
        clip = compositor.CreateGeometricClip(corners);
        visual.Clip = clip;
        brush = compositor.CreateHostBackdropBrush();
        visual.Brush = brush;
        target.Root = visual;
    }

    public void Set(double strength)
    {
        frost = (float)Math.Clamp(strength, 0, 1);
        Update();
    }

    private void Update()
    {
        if (!Available) return;
        var hwnd = new WindowInteropHelper(panel).Handle;
        if (!panel.IsVisible || frost == 0 || hwnd == 0 || !GetWindowRect(hwnd, out var rect)) {
            if (surface != 0) ShowWindow(surface, 0);
            return;
        }
        try {
            if (surface == 0) Create();
            var size = new Vector2(rect.Right-rect.Left, rect.Bottom-rect.Top);
            if (size.X <= 0 || size.Y <= 0) return;
            visual!.Size = size;
            visual.Opacity = frost;
            corners!.Size = size;
            corners.CornerRadius = new Vector2(30f * (float)VisualTreeHelper.GetDpi(panel).DpiScaleX);
            const int noActivate = 0x10, showWindow = 0x40;
            if (!SetWindowPos(surface, hwnd, rect.Left, rect.Top, (int)size.X, (int)size.Y, noActivate | showWindow))
                throw new InvalidOperationException("无法定位磨砂背景");
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or InvalidCastException
                                   or NotSupportedException or ArgumentException or UnauthorizedAccessException) {
            // The graphics driver, remote desktop or a Windows policy may
            // prohibit host backdrops. Keep the base window usable.
            System.Diagnostics.Trace.WriteLine(ex.Message);
            Dispose();
        }
    }

    public void Dispose()
    {
        if (!Available) return;
        if (surface != 0) ShowWindow(surface, 0);
        Available = false;
        if (target != null) target.Root = null;
        target?.Dispose();
        visual?.Dispose();
        brush?.Dispose();
        clip?.Dispose();
        corners?.Dispose();
        compositor?.Dispose();
        if (surface != 0) DestroyWindow(surface);
        surface = 0;
        if (dispatcher != 0) Marshal.Release(dispatcher);
        dispatcher = 0;
    }

    [StructLayout(LayoutKind.Sequential)] private struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] private struct QueueOptions { public int Size, ThreadType, ApartmentType; }

    [ComImport, Guid("29E691FA-4567-4DCA-B319-D0F207EB6807"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDesktopInterop {
        void CreateDesktopWindowTarget(nint hwnd, [MarshalAs(UnmanagedType.Bool)] bool isTopmost, out nint target);
    }
    [DllImport("CoreMessaging.dll")] private static extern int CreateDispatcherQueueController(QueueOptions options, out nint controller);
    [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(nint window, int attr, ref int value, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern nint CreateWindowExW(uint styleEx, string cls, string title, uint style,
        int x, int y, int width, int height, nint parent, nint menu, nint instance, nint param);
    [DllImport("user32.dll")] private static extern bool DestroyWindow(nint window);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(nint window, out Rect rect);
    [DllImport("user32.dll")] private static extern bool ShowWindow(nint window, int cmd);
    [DllImport("user32.dll")] private static extern bool SetWindowPos(nint window, nint after, int x, int y,
        int width, int height, int flags);
}
