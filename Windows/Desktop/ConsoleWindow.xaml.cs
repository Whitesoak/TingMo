using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;
using Path = System.IO.Path;

namespace TingMo;

public record Options
{
    public static string SettingsPath => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "TingMo", "settings.json");
    public bool Microphone { get; set; }
    public bool Automatic { get; set; } = true;
    public bool Srt { get; set; }
    public bool Spoken { get; set; } = true;
    public string Language { get; set; } = "zh";
    public string Terms { get; set; } = "";
    public string Folder { get; set; } = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "听墨记录");
    public int Size { get; set; } = 23;
    public double Opacity { get; set; }
    public double Frost { get; set; }
    public double? CaptionLeft { get; set; }
    public double? CaptionTop { get; set; }
    public static Options Load()
    {
        try { return JsonSerializer.Deserialize<Options>(File.ReadAllText(SettingsPath)) ?? new(); }
        catch { return new(); }
    }
}

public partial class Overlay : Window
{
    private readonly ConsoleWindow console;
    private readonly Options position;
    private readonly GlassBackdrop behind;
    private Point? grab;
    private Popup? editor;
    public bool SupportsFrost => behind.Available;

    public Overlay(ConsoleWindow console, Options settings)
    {
        this.console = console;
        position = settings;
        InitializeComponent();
        behind = new GlassBackdrop(this);
        IsVisibleChanged += (_, _) => { if (!IsVisible && editor != null) editor.IsOpen = false; };
        var desktop = SystemParameters.WorkArea;
        Width = Math.Min(640, desktop.Width - 40);
        Left = desktop.Left + (desktop.Width - Width) / 2;
        Top = desktop.Bottom - 204;
        if (settings.CaptionLeft is double x && settings.CaptionTop is double y &&
            x+Width >= SystemParameters.VirtualScreenLeft+100 && y >= SystemParameters.VirtualScreenTop &&
            x <= SystemParameters.VirtualScreenLeft+SystemParameters.VirtualScreenWidth-100 &&
            y <= SystemParameters.VirtualScreenTop+SystemParameters.VirtualScreenHeight-36) {
            Left = x;
            Top = y;
        }
        Refresh(settings);
    }
    public void Refresh(Options options)
    {
        // A completely zero alpha would pass mouse events to the app below.
        byte alpha = (byte)Math.Max(1, Math.Round(255 * Math.Clamp(options.Opacity, 0, 1)));
        Shell.Background = new SolidColorBrush(Color.FromArgb(alpha, 14, 18, 21));
        behind.Set(alpha == 255 ? 0 : options.Frost);
        Line.FontSize = options.Size;
        Line.LineHeight = options.Size * 1.4;
        Scroller.Height = Line.LineHeight * 2 + 6;
    }
    public void Caption(string text) { Line.Text = text; Scroller.ScrollToEnd(); }
    private Button? ButtonAt(Point point)
    {
        foreach (var item in new[] { CloseButton, ConsoleButton, GlassButton }) {
            var local = Shell.TranslatePoint(point, item);
            if (new Rect(item.RenderSize).Contains(local)) return item;
        }
        return null;
    }

    internal void VerifyDragTargets()
    {
        Point Center(FrameworkElement item) => item.TranslatePoint(
            new Point(item.ActualWidth / 2, item.ActualHeight / 2), Shell);
        if (ButtonAt(Center(Scroller)) != null || ButtonAt(Center(Grip)) != null)
            throw new InvalidOperationException("浮窗拖动区域与按钮重叠");
        foreach (var b in new[] { CloseButton, ConsoleButton, GlassButton })
            if (ButtonAt(Center(b)) != b || b.ActualWidth < 44 || b.ActualHeight < 40 ||
                ButtonAt(b.TranslatePoint(new Point(2,2), Shell)) != b)
                throw new InvalidOperationException("浮窗按钮点击范围过小");
        var sliders = new GlassControls(position, SupportsFrost);
        if (sliders.Shade != position.Opacity || sliders.Frost != position.Frost)
            throw new InvalidOperationException("外观设置读取失败");
        foreach (var value in new[] { 0.0, 0.5, 1.0 }) {
            Refresh(position with { Opacity = value, Frost = 1 - value });
            if (SupportsFrost && behind.Active != (value < 1))
                throw new InvalidOperationException("磨砂层开关失效");
            var alpha = ((SolidColorBrush)Shell.Background).Color.A;
            if (Math.Abs(alpha / 255.0 - value) > .005 || Line.Opacity != 1)
                throw new InvalidOperationException("浮窗透明度检查失败");
        }
        Refresh(position);
    }

    private void BeginGrab(object sender, MouseButtonEventArgs e)
    {
        if (Shell.CaptureMouse()) {
            grab = e.GetPosition(Shell);
            e.Handled = true;
        }
    }
    private void MoveGrab(object sender, MouseEventArgs e)
    {
        if (grab == null || e.LeftButton != MouseButtonState.Pressed || !Shell.IsMouseCaptured ||
            (e.GetPosition(Shell)-grab.Value).Length < 4) return;
        grab = null;
        Shell.ReleaseMouseCapture();
        DragMove();
        position.CaptionLeft = Left;
        position.CaptionTop = Top;
    }
    private void EndGrab(object sender, MouseButtonEventArgs e)
    {
        if (grab == null) return;
        var button = ButtonAt(grab.Value);
        grab = null;
        Shell.ReleaseMouseCapture();
        e.Handled = true;
        if (button != null && button == ButtonAt(e.GetPosition(Shell)))
            button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
    }
    private void EditGlass(object sender, RoutedEventArgs e)
    {
        if (editor?.IsOpen == true) { editor.IsOpen = false; return; }
        var sliders = new GlassControls(position, SupportsFrost);
        sliders.Changed += () => {
            position.Opacity = sliders.Shade;
            position.Frost = sliders.Frost;
            Refresh(position);
        };
        editor = new Popup { PlacementTarget = Shell, Placement = PlacementMode.Top, StaysOpen = false,
            AllowsTransparency = true, Child = new Border { Width = 290, Padding = new Thickness(18,10,18,16),
                Background = Brushes.White, BorderBrush = Brushes.LightGray, BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(20), Child = sliders } };
        editor.Closed += (_, _) => console.SaveOptions();
        editor.IsOpen = true;
    }
    private void Console(object sender, RoutedEventArgs e) { console.WindowState = WindowState.Normal; console.Activate(); }
    private void HidePanel(object sender, RoutedEventArgs e) => console.SetOverlay(false);
    protected override void OnClosing(CancelEventArgs e)
    {
        if (!console.Exiting) { e.Cancel = true; console.SetOverlay(false); }
        base.OnClosing(e);
    }
}

public partial class ConsoleWindow : Window
{
    private static readonly string[] Languages = ["zh", "auto", "yue", "en", "ja", "ko"];
    private readonly Options options = Options.Load();
    private readonly Overlay overlay;
    private readonly DispatcherTimer ticker = new() { Interval = TimeSpan.FromMilliseconds(60) };
    private readonly List<Caption> lines = new();
    private readonly Rectangle[] bars = new Rectangle[72];
    private Session? session;
    private bool changing, recording, closing;
    private string current = "", draft = "";
    private double level;
    public bool Exiting { get; private set; }

    [STAThread]
    public static void Main(string[] args)
    {
        // A relative model path also works with native libraries that expect
        // narrow paths, including on computers with non-ASCII account names.
        Directory.SetCurrentDirectory(AppContext.BaseDirectory);
        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
        var window = new ConsoleWindow();
        if (args.Contains("--smoke-test")) {
            window.Loaded += (_, _) => {
                window.SetOverlay(true);
                window.Display("听墨 · 字幕窗口自检");
                window.Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, new Action(() => {
                    window.overlay.VerifyDragTargets();
                    window.Close();
                }));
            };
        }
        app.Run(window);
    }

    public ConsoleWindow()
    {
        InitializeComponent();
        SourceChoice.SelectedIndex = options.Microphone ? 1 : 0;
        LanguageChoice.SelectedIndex = Math.Max(0, Array.IndexOf(Languages, options.Language));
        FormatChoice.SelectedIndex = options.Srt ? 1 : 0;
        Automatic.IsChecked = options.Automatic;
        overlay = new(this, options);
        FolderLabel();
        for (int i = 0; i < bars.Length; i++) {
            var bar = new Rectangle { Width = 2.7, RadiusX = 1.4, RadiusY = 1.4, Fill = new SolidColorBrush(Color.FromRgb(117, 244, 199)) };
            bars[i] = bar;
            Meter.Children.Add(bar);
        }
        Meter.SizeChanged += (_, _) => IdleWave();
        ticker.Tick += (_, _) => {
            if (session == null) return;
            TimeLabel.Text = Transcript.Time(session.Elapsed);
            for (int i = 0; i < bars.Length - 1; i++) Draw(i, bars[i+1].Height / 61);
            Draw(bars.Length-1, level);
            level *= 0.72;
        };
        Closing += Shutdown;
    }

    private void Draw(int i, double strength)
    {
        var bar = bars[i];
        bar.Height = Math.Max(2.7, 61 * strength);
        bar.Opacity = Math.Min(1, 0.4 + strength);
        Canvas.SetTop(bar, (65 - bar.Height) / 2);
        Canvas.SetLeft(bar, (i + 0.5) * Meter.ActualWidth / bars.Length - 1.35);
    }
    private void IdleWave()
    {
        for (int i = 0; i < bars.Length; i++) {
            double t = (double)i / bars.Length;
            double Bell(double center) => Math.Exp(-Math.Pow((t-center)/0.074,2));
            Draw(i, (0.58*Bell(.28)+Bell(.48)+.38*Bell(.64)+.24*Bell(.81))*(.64+.24*Math.Sin(99*t)));
        }
    }

    internal void SaveOptions()
    {
        options.Microphone = SourceChoice.SelectedIndex == 1;
        options.Automatic = Automatic.IsChecked == true;
        options.Srt = FormatChoice.SelectedIndex == 1;
        options.Language = Languages[LanguageChoice.SelectedIndex];
        try {
            Directory.CreateDirectory(Path.GetDirectoryName(Options.SettingsPath)!);
            File.WriteAllText(Options.SettingsPath, JsonSerializer.Serialize(options));
        } catch { Note.Text = "无法保存偏好设置"; }
    }
    private void Controls()
    {
        Listen.IsEnabled = Record.IsEnabled = !changing;
        SourceChoice.IsEnabled = LanguageChoice.IsEnabled = ChangeFolder.IsEnabled =
            FormatChoice.IsEnabled = session == null && !changing;
        Listen.Content = session == null ? "▶   开始识别" : "■   结束识别";
        RecordText.Text = recording ? "停止记录" : "开始记录";
        RecordLabel.Text = recording ? "●  记录中" : "";
    }
    private void Display(string text)
    {
        current = text;
        CaptionLabel.Text = text;
        CaptionScroll.ScrollToEnd();
        overlay.Caption(text);
    }
    private void ShowSpeech()
    {
        var pending = draft.Split('\n', StringSplitOptions.RemoveEmptyEntries);
        var recent = lines.TakeLast(2).Select(c => c.Text).Concat(pending).TakeLast(2);
        Display(string.Join("\n", recent));
    }

    private void UI(Action a) => Dispatcher.BeginInvoke(a);
    private async void Failure(string message)
    {
        if (!changing && session != null) await Stop();
        if (!closing) MessageBox.Show(this, message, "听墨", MessageBoxButton.OK, MessageBoxImage.Warning);
    }
    private async Task Start(bool save)
    {
        if (changing || session != null) return;
        changing = true;
        SaveOptions();
        StateLabel.Text = "正在加载本地模型…";
        var next = new Session(options with {}, c => UI(() => {
            draft = "";
            lines.Add(c);
            ShowSpeech();
        }), text => UI(() => { draft = text; ShowSpeech(); }),
        message => UI(() => Failure(message)),
        path => UI(() => {
            recording = path != null;
            Note.Text = recording ? $"正在保存 {Path.GetExtension(path)?.TrimStart('.').ToUpperInvariant()} 文字" : "本地识别  ·  不保存音频";
            Controls();
        }), value => UI(() => level = Math.Max(level, value)));
        session = next;
        Controls();
        try {
            await next.Start(save);
            lines.Clear();
            draft = "";
            StateLabel.Text = "识别中";
            TimeLabel.Text = "00:00:00";
            Display(options.Microphone ? "正在听，请说话…" : "等待电脑播放语音…");
            SetOverlay(true);
            ticker.Start();
        } catch (Exception ex) {
            await next.Stop();
            session = null;
            recording = false;
            StateLabel.Text = "启动失败";
            MessageBox.Show(this, ex.Message, "请检查默认声音设备和模型文件");
        } finally {
            changing = false;
            Controls();
            if (closing) Close();
        }
    }

    private async Task Stop()
    {
        if (session == null || changing) return;
        changing = true;
        Controls();
        StateLabel.Text = "正在定稿…";
        try { await session.Stop(); }
        catch (Exception ex) { MessageBox.Show(this, ex.Message, "听墨"); }
        session = null;
        ticker.Stop();
        recording = changing = false;
        StateLabel.Text = "识别已结束";
        Note.Text = "本地识别  ·  不保存音频";
        SetOverlay(false);
        IdleWave();
        Controls();
        if (closing) UI(Close);
    }
    private async void Shutdown(object? sender, CancelEventArgs e)
    {
        if (Exiting) return;
        closing = true;
        if (changing) { e.Cancel = true; return; }
        if (session != null) {
            e.Cancel = true;
            await Stop();
            return;
        }
        Exiting = true;
        SaveOptions();
        overlay.Close();
    }
    private async void ToggleListen(object sender, RoutedEventArgs e)
    {
        if (session == null) await Start(Automatic.IsChecked == true);
        else await Stop();
    }
    private async void ToggleRecord(object sender, RoutedEventArgs e)
    {
        if (session == null) await Start(true);
        else { Record.IsEnabled = false; session.Switch(!recording); }
    }
    public void SetOverlay(bool open)
    {
        if (open) {
            overlay.Caption(current.Length == 0 ? "实时字幕将在这里显示" : current);
            overlay.Show();
        } else overlay.Hide();
        FloatButton.Content = open ? "隐藏浮窗" : "字幕浮窗";
    }
    private void ToggleFloat(object sender, RoutedEventArgs e) => SetOverlay(!overlay.IsVisible);
    private void FolderLabel()
    {
        Location.Text = new DirectoryInfo(options.Folder).Name;
        Location.ToolTip = options.Folder;
    }
    private void SelectFolder(object sender, RoutedEventArgs e)
    {
        var picker = new OpenFolderDialog { Title = "选择记录目录", InitialDirectory = options.Folder };
        if (picker.ShowDialog(this) == true) {
            options.Folder = picker.FolderName;
            FolderLabel();
            SaveOptions();
        }
    }
    private void OpenFolder(object sender, RoutedEventArgs e)
    {
        try {
            Directory.CreateDirectory(options.Folder);
            Process.Start(new ProcessStartInfo(options.Folder) { UseShellExecute = true });
        } catch (Exception ex) { MessageBox.Show(this, ex.Message, "听墨"); }
    }
    private Window Dialog(string title, StackPanel panel) => new() {
        Owner = this, Title = title, Width = 400, SizeToContent = SizeToContent.Height,
        WindowStartupLocation = WindowStartupLocation.CenterOwner, FontFamily = FontFamily,
        ResizeMode = ResizeMode.NoResize, Content = panel, Background = Background
    };
    private void History(object sender, RoutedEventArgs e)
    {
        var panel = new StackPanel { Margin = new Thickness(16) };
        var dialog = Dialog("本次全文", panel);
        var box = new TextBox { Height = 290, IsReadOnly = true, TextWrapping = TextWrapping.Wrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(10), FontSize = 14,
            Text = string.Join("\r\n", lines.Select(c => $"[{Transcript.Time(c.Start)}] {c.Text}")) + (draft.Length == 0 ? "" : "\r\n" + draft) };
        var copy = new Button { Content = "复制全文", Margin = new Thickness(0,12,0,0) };
        copy.Click += (_, _) => { if (box.Text.Length > 0) { box.SelectAll(); box.Copy(); copy.Content = "已复制"; } };
        panel.Children.Add(box);
        panel.Children.Add(copy);
        dialog.ShowDialog();
    }
    private void Preferences(object sender, RoutedEventArgs e)
    {
        var panel = new StackPanel { Margin = new Thickness(20) };
        var dialog = Dialog("字幕设置", panel);
        void Title(string text) => panel.Children.Add(new TextBlock { Text = text, Margin = new Thickness(0, 10, 0, 8) });
        Title("浮窗字号");
        var size = new Slider { Minimum = 16, Maximum = 34, IsSnapToTickEnabled = true, TickFrequency = 1, Value = options.Size };
        panel.Children.Add(size);
        var glass = new GlassControls(options, overlay.SupportsFrost);
        panel.Children.Add(glass);
        void Preview() => overlay.Refresh(options with {
            Size = (int)size.Value, Opacity = glass.Shade, Frost = glass.Frost });
        size.ValueChanged += (_, _) => Preview();
        glass.Changed += Preview;
        dialog.Closed += (_, _) => overlay.Refresh(options);
        var spoken = new CheckBox { Content = "保留口述数字（下次识别生效）", IsChecked = options.Spoken, Margin = new Thickness(0,14,0,4) };
        panel.Children.Add(spoken);
        Title("固定纠错，每行一条，例如 听莫 => 听墨");
        var terms = new TextBox { AcceptsReturn = true, Height = 112, Padding = new Thickness(6), Text = options.Terms, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        panel.Children.Add(terms);
        var save = new Button { Content = "保存设置", Margin = new Thickness(0,16,0,0) };
        save.Click += (_, _) => {
            options.Size = (int)size.Value;
            options.Opacity = glass.Shade;
            options.Frost = glass.Frost;
            options.Terms = terms.Text;
            options.Spoken = spoken.IsChecked == true;
            SaveOptions();
            overlay.Refresh(options);
            dialog.Close();
        };
        panel.Children.Add(save);
        dialog.ShowDialog();
    }
}
