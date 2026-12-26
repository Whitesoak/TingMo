using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;

namespace TingMo;

internal sealed class GlassControls : StackPanel
{
    private readonly Slider shade;
    private readonly Slider frost;
    public double Shade => shade.Value;
    public double Frost => frost.Value;
    public event Action? Changed;

    private Slider Row(string title, double value)
    {
        var header = new DockPanel { Margin = new Thickness(0,8,0,3) };
        var number = new TextBlock { Foreground = Brushes.Teal };
        DockPanel.SetDock(number, Dock.Right);
        header.Children.Add(number);
        header.Children.Add(new TextBlock { Text = title });
        Children.Add(header);
        var bar = new Slider { Minimum = 0, Maximum = 1, Value = value,
            TickFrequency = 0.01, SmallChange = 0.01, LargeChange = 0.1,
            IsMoveToPointEnabled = true, IsSnapToTickEnabled = true };
        System.Windows.Automation.AutomationProperties.SetName(bar, title);
        number.Text = $"{bar.Value*100:0}%";
        bar.ValueChanged += (_, _) => {
            number.Text = $"{bar.Value*100:0}%";
            Changed?.Invoke();
        };
        Children.Add(bar);
        return bar;
    }

    public GlassControls(Options values, bool supportsFrost)
    {
        shade = Row("背景不透明度", values.Opacity);
        frost = Row("磨砂程度", values.Frost);
        frost.IsEnabled = supportsFrost;
        if (!supportsFrost)
            Children.Add(new TextBlock { Text = "系统磨砂不可用，请使用透明底色。", FontSize = 12, Foreground = Brushes.DimGray });
        var buttons = new UniformGrid { Rows = 1, Margin = new Thickness(-3,8,-3,2) };
        void Add(string label, double opacity, double? blur) {
            var button = new Button { Content = label, Margin = new Thickness(3,0,3,0), Height = 32 };
            button.Click += (_, _) => {
                if (blur.HasValue) frost.Value = blur.Value;
                shade.Value = opacity;
            };
            buttons.Children.Add(button);
        }
        Add("清玻璃", 0, 0);
        if (supportsFrost) Add("磨砂", 0, .75);
        Add("实色", 1, null);
        Children.Add(buttons);
    }
}
