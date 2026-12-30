using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Shapes;
using System.Windows.Threading;

namespace WorldClock;

public sealed class ClockSurface : Border
{
    private readonly Canvas _rootCanvas = new();
    private readonly List<HorizonVisual> _horizonMarkers = [];
    private readonly DispatcherTimer _animTimer = new(DispatcherPriority.Render);

    public event Action? PreviousRequested;
    public event Action? NextRequested;
    public event Action? SettingsRequested;

    public ClockSurface()
    {
        CornerRadius = new CornerRadius(GridMetrics.Radius);
        BorderThickness = new Thickness(0.75);
        Background = new LinearGradientBrush(
            new GradientStopCollection
            {
                new(WeatherIcons.ColorFromHex(0x23306A), 0.0),
                new(WeatherIcons.ColorFromHex(0x1A2252), 0.5),
                new(WeatherIcons.ColorFromHex(0x121839), 1.0),
            },
            new Point(0.5, 0), new Point(0.5, 1)
        );
        BorderBrush = new LinearGradientBrush(
            new GradientStopCollection
            {
                new(WeatherIcons.ColorFromHex(0xC8D2FF, (byte)(255 * 0.34)), 0.0),
                new(WeatherIcons.ColorFromHex(0xC8D2FF, (byte)(255 * 0.10)), 1.0),
            },
            new Point(0.5, 0), new Point(0.5, 1)
        );
        ClipToBounds = true;
        Child = _rootCanvas;
        Unloaded += (_, _) => _animTimer.Stop();
        _animTimer.Tick += (_, _) => AnimateFrame();
    }

    public void RenderState(
        IReadOnlyList<City> shownCities,
        int totalCityCount,
        IReadOnlyDictionary<string, DailyTemps> temps,
        DateTimeOffset now,
        bool use12Hour,
        bool showHoverControls,
        bool allowAnimation = true)
    {
        double cardWidth = GridMetrics.CardWidth(shownCities.Count);
        Width = cardWidth;
        Height = GridMetrics.Height;
        _rootCanvas.Width = cardWidth;
        _rootCanvas.Height = GridMetrics.Height;
        _rootCanvas.Clip = new RectangleGeometry(new Rect(0, 0, cardWidth, GridMetrics.Height), GridMetrics.Radius, GridMetrics.Radius);

        _rootCanvas.Children.Clear();
        _horizonMarkers.Clear();

        var readings = shownCities.Select(c => SkyMath.Read(c, now, use12Hour: use12Hour)).ToList();

        // 1. Columns + Column ambient light + dividers + text + temp bars
        for (int i = 0; i < shownCities.Count; i++)
        {
            var city = shownCities[i];
            var r = readings[i];
            temps.TryGetValue(city.Id, out var w);
            var t = w?.Today(city.TimeZone, now);
            double colX = i * GridMetrics.Col;

            var colCanvas = BuildColumn(city, r, w, t, leftDivider: i > 0, hideWeatherIcon: showHoverControls && i == shownCities.Count - 1);
            Canvas.SetLeft(colCanvas, colX);
            Canvas.SetTop(colCanvas, 0);
            _rootCanvas.Children.Add(colCanvas);
        }

        // 2. Solar horizon dashed line + Catmull-Rom path
        if (readings.Count > 0)
        {
            AddSunPath(readings.Select(x => x.SkyHeight).ToList(), cardWidth);
        }

        // 3. Sky Markers on curve
        for (int i = 0; i < readings.Count; i++)
        {
            var r = readings[i];
            double cx = GridMetrics.Col * (i + 0.5);
            double cy = SkyMath.CurveY(r.SkyHeight);
            var marker = BuildSkyMarker(r);
            Canvas.SetLeft(marker, cx - 12);
            Canvas.SetTop(marker, cy - 12);
            _rootCanvas.Children.Add(marker);
        }

        // 4. Hover-only subtle icon controls (edge chevrons + top-right gear)
        if (showHoverControls)
        {
            if (totalCityCount > CityStore.VisibleColumns)
            {
                var leftBtn = BuildHoverButton("‹", "Previous city", () => PreviousRequested?.Invoke());
                Canvas.SetLeft(leftBtn, 3);
                Canvas.SetTop(leftBtn, GridMetrics.Horizon - 13);
                _rootCanvas.Children.Add(leftBtn);

                var rightBtn = BuildHoverButton("›", "Next city", () => NextRequested?.Invoke());
                Canvas.SetLeft(rightBtn, Math.Max(3, cardWidth - 29));
                Canvas.SetTop(rightBtn, GridMetrics.Horizon - 13);
                _rootCanvas.Children.Add(rightBtn);
            }
            var gearBtn = BuildHoverGearButton("Manage Cities & Settings", () => SettingsRequested?.Invoke());
            Canvas.SetLeft(gearBtn, Math.Max(3, cardWidth - 29));
            Canvas.SetTop(gearBtn, 4);
            _rootCanvas.Children.Add(gearBtn);
        }

        if (allowAnimation && _horizonMarkers.Count > 0)
        {
            AnimateFrame();
            _animTimer.Start();
        }
        else
        {
            _animTimer.Stop();
            foreach (var marker in _horizonMarkers) marker.Update(1.0);
        }
    }

    private Canvas BuildColumn(City city, Reading r, DailyTemps? w, (double Low, double High)? t, bool leftDivider, bool hideWeatherIcon)
    {
        var col = new Canvas { Width = GridMetrics.Col, Height = GridMetrics.Height, ClipToBounds = true };

        // ColumnLight
        AddColumnLight(col, r);

        if (leftDivider)
        {
            var div = new Rectangle
            {
                Width = 0.5,
                Height = GridMetrics.Height,
                Fill = new SolidColorBrush(Color.FromArgb(20, 255, 255, 255)),
            };
            col.Children.Add(div);
        }

        // City Name + Weather Icon centered at NameTop
        var nameRow = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        var nameText = new TextBlock
        {
            Text = city.Name,
            FontFamily = new FontFamily("Segoe UI"),
            FontSize = 11.5,
            FontWeight = FontWeights.Medium,
            Foreground = new SolidColorBrush(Color.FromArgb(219, 255, 255, 255)),
            TextTrimming = TextTrimming.CharacterEllipsis,
            MaxWidth = hideWeatherIcon ? GridMetrics.Col - 32 : GridMetrics.Col - 24,
            VerticalAlignment = VerticalAlignment.Center,
        };
        nameRow.Children.Add(nameText);

        var icon = hideWeatherIcon ? null : WeatherIcons.BuildConditionIcon(w?.Code, r.IsNight);
        if (icon != null)
        {
            if (icon is FrameworkElement fe)
            {
                fe.Margin = new Thickness(3.5, 0, 0, 0);
                fe.VerticalAlignment = VerticalAlignment.Center;
            }
            nameRow.Children.Add(icon);
        }

        var nameHost = new Border
        {
            Width = hideWeatherIcon ? GridMetrics.Col - 32 : GridMetrics.Col - 8,
            Height = GridMetrics.NameH,
            Child = nameRow,
        };
        Canvas.SetLeft(nameHost, 4);
        Canvas.SetTop(nameHost, GridMetrics.NameTop);
        col.Children.Add(nameHost);

        // Time (+ dayShift + AM/PM)
        var timePanel = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        if (r.DayShift != 0)
        {
            var shiftText = new TextBlock
            {
                Text = r.DayShift > 0 ? "+" : "−",
                FontFamily = new FontFamily("Segoe UI"),
                FontSize = r.AmPm == null ? 18 : 14,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Color.FromArgb(199, 255, 255, 255)),
                VerticalAlignment = VerticalAlignment.Bottom,
                Margin = new Thickness(0, 0, 0.5, 3),
            };
            timePanel.Children.Add(shiftText);
        }

        var timeText = new TextBlock
        {
            Text = r.Time,
            FontFamily = new FontFamily("Segoe UI"),
            FontSize = r.AmPm == null ? 27 : 22,
            FontWeight = FontWeights.Bold,
            Foreground = Brushes.White,
            VerticalAlignment = VerticalAlignment.Center,
        };
        Typography.SetNumeralAlignment(timeText, FontNumeralAlignment.Tabular);
        timePanel.Children.Add(timeText);

        if (r.AmPm != null)
        {
            var ampmText = new TextBlock
            {
                Text = r.AmPm,
                FontFamily = new FontFamily("Segoe UI"),
                FontSize = 9.5,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Color.FromArgb(194, 255, 255, 255)),
                VerticalAlignment = VerticalAlignment.Bottom,
                Margin = new Thickness(2, 0, 0, 4),
            };
            timePanel.Children.Add(ampmText);
        }

        var timeViewbox = new Viewbox
        {
            StretchDirection = StretchDirection.DownOnly,
            Stretch = Stretch.Uniform,
            Width = GridMetrics.Col - 4,
            Height = GridMetrics.TimeH,
            Child = timePanel,
        };
        Canvas.SetLeft(timeViewbox, 2);
        Canvas.SetTop(timeViewbox, GridMetrics.TimeTop);
        col.Children.Add(timeViewbox);

        // Date (M/d)
        var dateText = new TextBlock
        {
            Text = r.Date,
            FontFamily = new FontFamily("Segoe UI"),
            FontSize = 9.5,
            FontWeight = FontWeights.Medium,
            Foreground = new SolidColorBrush(WeatherIcons.ColorFromHex(0xC9D0F2, (byte)(255 * 0.62))),
            TextAlignment = TextAlignment.Center,
            Width = GridMetrics.Col - 6,
            Height = GridMetrics.DateH,
        };
        Typography.SetNumeralAlignment(dateText, FontNumeralAlignment.Tabular);
        Canvas.SetLeft(dateText, 3);
        Canvas.SetTop(dateText, GridMetrics.DateTop);
        col.Children.Add(dateText);

        // TempBar
        double barWidth = GridMetrics.Col - GridMetrics.Pad * 2;
        var tempBar = BuildTempBar(t, barWidth);
        Canvas.SetLeft(tempBar, GridMetrics.Pad);
        Canvas.SetTop(tempBar, GridMetrics.BarY);
        col.Children.Add(tempBar);

        // Celsius line
        var cText = new TextBlock
        {
            Text = TempScale.LowHigh(t),
            FontFamily = new FontFamily("Segoe UI"),
            FontSize = 13,
            FontWeight = FontWeights.SemiBold,
            Foreground = new SolidColorBrush(Color.FromArgb(242, 255, 255, 255)),
            TextAlignment = TextAlignment.Center,
            Width = GridMetrics.Col - 6,
            Height = GridMetrics.CH,
        };
        Typography.SetNumeralAlignment(cText, FontNumeralAlignment.Tabular);
        Canvas.SetLeft(cText, 3);
        Canvas.SetTop(cText, GridMetrics.CTop);
        col.Children.Add(cText);

        // Fahrenheit line
        var fText = new TextBlock
        {
            Text = TempScale.LowHigh(t, TempScale.Fahrenheit),
            FontFamily = new FontFamily("Segoe UI"),
            FontSize = 10.5,
            FontWeight = FontWeights.Medium,
            Foreground = new SolidColorBrush(WeatherIcons.ColorFromHex(0xC9D0F2, (byte)(255 * 0.72))),
            TextAlignment = TextAlignment.Center,
            Width = GridMetrics.Col - 6,
            Height = GridMetrics.FH,
        };
        Typography.SetNumeralAlignment(fText, FontNumeralAlignment.Tabular);
        Canvas.SetLeft(fText, 3);
        Canvas.SetTop(fText, GridMetrics.FTop);
        col.Children.Add(fText);

        return col;
    }

    private static void AddColumnLight(Canvas col, Reading r)
    {
        double y = SkyMath.CurveY(r.SkyHeight);
        var phase = SkyMath.Phase(r);
        switch (phase)
        {
            case SkyPhase.Day:
                double k = r.SkyHeight;
                col.Children.Add(new Rectangle
                {
                    Width = GridMetrics.Col,
                    Height = GridMetrics.Height,
                    Fill = new SolidColorBrush(Color.FromArgb((byte)(255 * (0.025 + 0.045 * k)), 255, 255, 255)),
                    IsHitTestVisible = false,
                });
                var dayGrad = new RadialGradientBrush(
                    WeatherIcons.ColorFromHex(0xFFD58A, (byte)(255 * (0.10 + 0.10 * k))),
                    Colors.Transparent)
                {
                    Center = new Point(0.5, y / GridMetrics.Height),
                    GradientOrigin = new Point(0.5, y / GridMetrics.Height),
                    RadiusX = 52.0 / GridMetrics.Col,
                    RadiusY = 52.0 / GridMetrics.Height,
                };
                col.Children.Add(new Rectangle
                {
                    Width = GridMetrics.Col,
                    Height = GridMetrics.Height,
                    Fill = dayGrad,
                    IsHitTestVisible = false,
                });
                break;

            case SkyPhase.Sunrise:
            case SkyPhase.Sunset:
            case SkyPhase.Moonrise:
                var (glow, a0, a1, radius) = phase switch
                {
                    SkyPhase.Sunrise => (0xF4A6A0u, 0.30, 0.08, 58.0),
                    SkyPhase.Sunset => (0xF2804Fu, 0.30, 0.08, 58.0),
                    _ => (0xB98AE0u, 0.24, 0.06, 52.0),
                };
                var twiGrad = new RadialGradientBrush
                {
                    Center = new Point(0.5, GridMetrics.Horizon / GridMetrics.Height),
                    GradientOrigin = new Point(0.5, GridMetrics.Horizon / GridMetrics.Height),
                    RadiusX = (radius * 1.25) / GridMetrics.Col,
                    RadiusY = (radius * 0.8) / GridMetrics.Height,
                    GradientStops =
                    {
                        new(WeatherIcons.ColorFromHex(glow, (byte)(255 * a0)), 0.0),
                        new(WeatherIcons.ColorFromHex(glow, (byte)(255 * a1)), 0.55),
                        new(Colors.Transparent, 1.0),
                    },
                };
                col.Children.Add(new Rectangle
                {
                    Width = GridMetrics.Col,
                    Height = GridMetrics.Height,
                    Fill = twiGrad,
                    IsHitTestVisible = false,
                });
                break;

            case SkyPhase.Night:
                col.Children.Add(new Rectangle
                {
                    Width = GridMetrics.Col,
                    Height = GridMetrics.Height,
                    Fill = new SolidColorBrush(Color.FromArgb((byte)(255 * (0.10 - 0.12 * r.SkyHeight)), 0, 0, 0)),
                    IsHitTestVisible = false,
                });
                var nightGrad = new RadialGradientBrush(
                    WeatherIcons.ColorFromHex(0xA9B4FF, (byte)(255 * 0.07)),
                    Colors.Transparent)
                {
                    Center = new Point(0.5, y / GridMetrics.Height),
                    GradientOrigin = new Point(0.5, y / GridMetrics.Height),
                    RadiusX = 30.0 / GridMetrics.Col,
                    RadiusY = 30.0 / GridMetrics.Height,
                };
                col.Children.Add(new Rectangle
                {
                    Width = GridMetrics.Col,
                    Height = GridMetrics.Height,
                    Fill = nightGrad,
                    IsHitTestVisible = false,
                });
                break;
        }
    }

    private void AddSunPath(List<double> heights, double width)
    {
        var horizon = new Line
        {
            X1 = 0, Y1 = GridMetrics.Horizon,
            X2 = width, Y2 = GridMetrics.Horizon,
            Stroke = new SolidColorBrush(Color.FromArgb(51, 255, 255, 255)),
            StrokeThickness = 0.75,
            StrokeDashArray = new DoubleCollection { 4, 4 },
            IsHitTestVisible = false,
        };
        _rootCanvas.Children.Add(horizon);

        var pts = new List<Point> { new(0, SkyMath.CurveY(heights[0])) };
        for (int i = 0; i < heights.Count; i++)
        {
            pts.Add(new Point(GridMetrics.Col * (i + 0.5), SkyMath.CurveY(heights[i])));
        }
        pts.Add(new Point(width, SkyMath.CurveY(heights[^1])));

        var fig = new PathFigure { StartPoint = pts[0], IsClosed = false };
        for (int i = 0; i < pts.Count - 1; i++)
        {
            var p0 = pts[Math.Max(i - 1, 0)];
            var p1 = pts[i];
            var p2 = pts[i + 1];
            var p3 = pts[Math.Min(i + 2, pts.Count - 1)];
            var c1 = new Point(p1.X + (p2.X - p0.X) / 6.0, p1.Y + (p2.Y - p0.Y) / 6.0);
            var c2 = new Point(p2.X - (p3.X - p1.X) / 6.0, p2.Y - (p3.Y - p1.Y) / 6.0);
            fig.Segments.Add(new BezierSegment(c1, c2, p2, true));
        }

        var geom = new PathGeometry([fig]);
        geom.Freeze();

        double top = GridMetrics.Horizon - GridMetrics.UpAmp;
        double bottom = GridMetrics.Horizon + GridMetrics.DownAmp;
        double Loc(double y) => (y - top) / (bottom - top);

        var shade = new LinearGradientBrush
        {
            MappingMode = BrushMappingMode.Absolute,
            StartPoint = new Point(0, top),
            EndPoint = new Point(0, bottom),
            GradientStops =
            {
                new(WeatherIcons.ColorFromHex(0xFFDB8A), 0.0),
                new(WeatherIcons.ColorFromHex(0xF6AE72), Loc(GridMetrics.Horizon - 3)),
                new(WeatherIcons.ColorFromHex(0xB4A2F2), Loc(GridMetrics.Horizon + 2)),
                new(WeatherIcons.ColorFromHex(0x7F8EF6), 1.0),
            },
        };
        shade.Freeze();

        var glowPath = new Path
        {
            Data = geom,
            Stroke = shade,
            StrokeThickness = 4,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            Opacity = 0.45,
            Effect = new BlurEffect { Radius = 5 },
            IsHitTestVisible = false,
        };
        _rootCanvas.Children.Add(glowPath);

        var solidPath = new Path
        {
            Data = geom,
            Stroke = shade,
            StrokeThickness = 1.6,
            StrokeStartLineCap = PenLineCap.Round,
            StrokeEndLineCap = PenLineCap.Round,
            IsHitTestVisible = false,
        };
        _rootCanvas.Children.Add(solidPath);
    }

    private UIElement BuildSkyMarker(Reading r)
    {
        double lift = GridMetrics.Horizon - SkyMath.CurveY(r.SkyHeight);
        switch (SkyMath.Phase(r))
        {
            case SkyPhase.Day:
                return WeatherIcons.BuildFilledSunMarker();
            case SkyPhase.Sunrise:
                return Animated(new HorizonSunVisual(rising: true, lift));
            case SkyPhase.Sunset:
                return Animated(new HorizonSunVisual(rising: false, lift));
            case SkyPhase.Moonrise:
                return Animated(new HorizonMoonVisual(drop: -lift));
            default:
                return WeatherIcons.BuildFilledMoonMarker();
        }
    }

    private Canvas Animated(HorizonVisual visual)
    {
        _horizonMarkers.Add(visual);
        return visual.Root;
    }

    private static Canvas BuildTempBar((double Low, double High)? t, double width)
    {
        var bar = new Canvas { Width = width, Height = GridMetrics.BarH + 4 };
        var track = new Border
        {
            Width = width,
            Height = GridMetrics.BarH,
            CornerRadius = new CornerRadius(GridMetrics.BarH / 2),
            Background = new SolidColorBrush(Color.FromArgb(26, 255, 255, 255)),
        };
        Canvas.SetTop(track, 2);
        bar.Children.Add(track);

        var zeroTick = new Rectangle
        {
            Width = 1,
            Height = GridMetrics.BarH + 4,
            Fill = new SolidColorBrush(Color.FromArgb(71, 255, 255, 255)),
        };
        Canvas.SetLeft(zeroTick, width * TempScale.Pos(0) - 0.5);
        Canvas.SetTop(zeroTick, 0);
        bar.Children.Add(zeroTick);

        if (t is not null)
        {
            double a = width * TempScale.Pos(t.Value.Low);
            double b = width * TempScale.Pos(t.Value.High);
            double w = Math.Max(b - a, GridMetrics.BarH + 2);
            var stops = TempScale.GradientStops(t.Value.Low, t.Value.High);
            var grad = new LinearGradientBrush { StartPoint = new Point(0, 0.5), EndPoint = new Point(1, 0.5) };
            foreach (var (loc, col) in stops)
            {
                grad.GradientStops.Add(new GradientStop(WeatherIcons.ColorFromHex(col), loc));
            }
            var fill = new Border
            {
                Width = w,
                Height = GridMetrics.BarH,
                CornerRadius = new CornerRadius(GridMetrics.BarH / 2),
                Background = grad,
            };
            Canvas.SetLeft(fill, Math.Min(a, width - w));
            Canvas.SetTop(fill, 2);
            bar.Children.Add(fill);
        }

        return bar;
    }

    private static Button BuildHoverButton(string text, string tooltip, Action onClick)
    {
        var btn = new Button
        {
            Content = new TextBlock
            {
                Text = text,
                FontSize = 14,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Color.FromArgb(235, 255, 255, 255)),
                Margin = new Thickness(0, -2, 0, 0),
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
            },
            Width = 26,
            Height = 26,
            Margin = new Thickness(2, 0, 0, 0),
            ToolTip = tooltip,
            Cursor = System.Windows.Input.Cursors.Hand,
            Style = CreateCircleButtonStyle(),
        };
        btn.Click += (_, e) => { e.Handled = true; onClick(); };
        return btn;
    }

    private static Button BuildHoverGearButton(string tooltip, Action onClick)
    {
        var gear = new Path
        {
            Data = Geometry.Parse("M 6 4.1 A 1.9 1.9 0 1 0 6 7.9 A 1.9 1.9 0 1 0 6 4.1 Z M 6 1.2 L 6.8 2.2 L 8.0 1.9 L 8.3 3.1 L 9.5 3.5 L 9.1 4.7 L 10.1 5.6 L 9.2 6.5 L 9.7 7.7 L 8.6 8.3 L 8.5 9.5 L 7.2 9.5 L 6.5 10.6 L 5.5 10.6 L 4.8 9.5 L 3.5 9.5 L 3.4 8.3 L 2.3 7.7 L 2.8 6.5 L 1.9 5.6 L 2.9 4.7 L 2.5 3.5 L 3.7 3.1 L 4.0 1.9 L 5.2 2.2 Z"),
            Stroke = new SolidColorBrush(Color.FromArgb(235, 255, 255, 255)),
            StrokeThickness = 1.0,
            Width = 12,
            Height = 12,
            Stretch = Stretch.Uniform,
        };
        var btn = new Button
        {
            Content = gear,
            Width = 26,
            Height = 26,
            Margin = new Thickness(3, 0, 0, 0),
            ToolTip = tooltip,
            Cursor = System.Windows.Input.Cursors.Hand,
            Style = CreateCircleButtonStyle(),
        };
        btn.Click += (_, e) => { e.Handled = true; onClick(); };
        return btn;
    }

    private static Style CreateCircleButtonStyle()
    {
        var style = new Style(typeof(Button));
        var template = new ControlTemplate(typeof(Button));
        var borderFactory = new FrameworkElementFactory(typeof(Border), "bd");
        borderFactory.SetValue(Border.WidthProperty, 22.0);
        borderFactory.SetValue(Border.HeightProperty, 22.0);
        borderFactory.SetValue(Border.CornerRadiusProperty, new CornerRadius(11));
        borderFactory.SetValue(Border.BackgroundProperty, new SolidColorBrush(WeatherIcons.ColorFromHex(0x0E1330, 230)));
        borderFactory.SetValue(Border.BorderBrushProperty, new SolidColorBrush(Color.FromArgb(62, 255, 255, 255)));
        borderFactory.SetValue(Border.BorderThicknessProperty, new Thickness(0.75));
        var cpFactory = new FrameworkElementFactory(typeof(ContentPresenter));
        cpFactory.SetValue(ContentPresenter.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        cpFactory.SetValue(ContentPresenter.VerticalAlignmentProperty, VerticalAlignment.Center);
        borderFactory.AppendChild(cpFactory);
        template.VisualTree = borderFactory;

        var hoverTrigger = new Trigger { Property = UIElement.IsMouseOverProperty, Value = true };
        hoverTrigger.Setters.Add(new Setter(Border.BackgroundProperty, new SolidColorBrush(Color.FromArgb(165, 20, 26, 60)), "bd"));
        template.Triggers.Add(hoverTrigger);

        style.Setters.Add(new Setter(Control.TemplateProperty, template));
        return style;
    }

    private void AnimateFrame()
    {
        var now = DateTimeOffset.UtcNow;
        double p = TwilightCycle.Progress(now);
        foreach (var marker in _horizonMarkers) marker.Update(p);
        _animTimer.Interval = TwilightCycle.NextDelay(now);
    }

    /// <summary>0 before a, 1 after b, smooth in between.</summary>
    private static double Ramp(double p, double a, double b) =>
        0.5 - 0.5 * Math.Cos(Math.PI * Math.Clamp((p - a) / (b - a), 0.0, 1.0));

    /// <summary>24x24 marker centred on the sun path. Update(1) is the resting pose.</summary>
    private abstract class HorizonVisual
    {
        protected const double SunTop = 5.5;
        public Canvas Root { get; } = new() { Width = 24, Height = 24, IsHitTestVisible = false };
        public abstract void Update(double p);

        /// <summary>Adds a sun that is cut off at the horizon line, `horizonY` px below the marker's top.</summary>
        protected Ellipse AddSun(uint c0, uint c1, double horizonY)
        {
            var clip = new Canvas { Width = 24, Height = horizonY, ClipToBounds = true };
            var sun = new Ellipse
            {
                Width = 13,
                Height = 13,
                Fill = new LinearGradientBrush(WeatherIcons.ColorFromHex(c0), WeatherIcons.ColorFromHex(c1), 90),
                Effect = new DropShadowEffect { Color = WeatherIcons.ColorFromHex(c1), BlurRadius = 7, ShadowDepth = 0, Opacity = 0.6 },
            };
            Canvas.SetLeft(sun, 5.5);
            clip.Children.Add(sun);
            Root.Children.Add(clip);
            return sun;
        }
    }

    /// <summary>Sun touching the horizon. `lift` = how far the marker's centre currently sits above the horizon line.</summary>
    private sealed class HorizonSunVisual : HorizonVisual
    {
        private readonly bool _rising;
        private readonly double _lift;
        private readonly Ellipse _sun;

        public HorizonSunVisual(bool rising, double lift)
        {
            _rising = rising;
            _lift = lift;
            uint c0 = rising ? 0xFFE3A0u : 0xFFB36Bu;
            uint c1 = rising ? 0xF8A36Eu : 0xEC5F45u;
            _sun = AddSun(c0, c1, 12 + lift);

            var line = new Border
            {
                Width = 26,
                Height = 1.4,
                CornerRadius = new CornerRadius(0.7),
                Background = new LinearGradientBrush(
                    new GradientStopCollection
                    {
                        new(WeatherIcons.ColorFromHex(c1, 0), 0.0),
                        new(WeatherIcons.ColorFromHex(c1, 242), 0.5),
                        new(WeatherIcons.ColorFromHex(c1, 0), 1.0),
                    },
                    new Point(0, 0.5), new Point(1, 0.5)
                ),
            };
            Canvas.SetLeft(line, -1);
            Canvas.SetTop(line, 11.3 + lift);
            Root.Children.Add(line);
        }

        public override void Update(double progress)
        {
            double p = _rising ? 1.0 - progress : progress; // sunrise is the sunset played backwards
            bool sinking = p < 0.7;
            Canvas.SetTop(_sun, SunTop + (sinking ? (_lift + 8) * Ramp(p, 0, 0.65) : 0));
            _sun.Opacity = sinking ? 1.0 : Ramp(p, 0.75, 1);
        }
    }

    /// <summary>
    /// After 18:00 the last of the sun slips under the horizon and the moon comes up into its place.
    /// `drop` = how far the marker's centre currently sits below the horizon line.
    /// </summary>
    private sealed class HorizonMoonVisual : HorizonVisual
    {
        private readonly double _drop;
        private readonly Ellipse _sun;
        private readonly UIElement _moon;

        public HorizonMoonVisual(double drop)
        {
            _drop = drop;
            _sun = AddSun(0xFFB36B, 0xEC5F45, 12 - drop);
            _moon = WeatherIcons.BuildFilledMoonMarker();
            Root.Children.Add(_moon);
        }

        public override void Update(double p)
        {
            Canvas.SetTop(_sun, SunTop - _drop + 8 * Ramp(p, 0.12, 0.5));
            _sun.Opacity = p < 0.5 ? Ramp(p, 0, 0.15) : 0;
            Canvas.SetTop(_moon, p < 0.3 ? 0 : 9 * (1 - Ramp(p, 0.45, 1)));
            _moon.Opacity = p < 0.3 ? 1 - Ramp(p, 0, 0.15) : Ramp(p, 0.45, 0.75);
        }
    }
}
