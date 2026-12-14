using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;

namespace WorldClock;

public static class WeatherIcons
{
    public static UIElement? BuildConditionIcon(int? code, bool night)
    {
        if (code is null) return null;
        var brush = new SolidColorBrush(Color.FromArgb(180, 255, 255, 255));
        brush.Freeze();

        var canvas = new Canvas { Width = 12, Height = 12, SnapsToDevicePixels = false };

        Path AddStroke(string data, double thickness = 1.1)
        {
            var p = new Path
            {
                Data = Geometry.Parse(data),
                Stroke = brush,
                StrokeThickness = thickness,
                StrokeStartLineCap = PenLineCap.Round,
                StrokeEndLineCap = PenLineCap.Round,
                StrokeLineJoin = PenLineJoin.Round,
            };
            canvas.Children.Add(p);
            return p;
        }

        switch (code.Value)
        {
            case 0:
                if (night)
                {
                    // Crescent moon + small star
                    AddStroke("M 7.8 2.2 A 4.1 4.1 0 1 0 9.9 8.2 A 3.2 3.2 0 1 1 7.8 2.2 Z", 1.0);
                    AddStroke("M 9.4 2.4 L 9.4 4.0 M 8.6 3.2 L 10.2 3.2", 0.9);
                }
                else
                {
                    // Sun with rays
                    AddStroke("M 6 3.8 A 2.2 2.2 0 1 1 5.99 3.8 Z", 1.05);
                    AddStroke("M 6 1.2 L 6 2.2 M 6 9.8 L 6 10.8 M 1.2 6 L 2.2 6 M 9.8 6 L 10.8 6 M 2.6 2.6 L 3.3 3.3 M 8.7 8.7 L 9.4 9.4 M 9.4 2.6 L 8.7 3.3 M 3.3 8.7 L 2.6 9.4", 0.95);
                }
                break;

            case 1:
            case 2:
                if (night)
                {
                    AddStroke("M 4.4 2.0 A 2.2 2.2 0 1 0 5.6 5.2 A 1.7 1.7 0 1 1 4.4 2.0 Z", 0.95);
                    AddStroke("M 3.6 9.5 L 8.8 9.5 A 1.8 1.8 0 0 0 8.9 5.9 A 2.4 2.4 0 0 0 4.4 5.5 A 1.9 1.9 0 0 0 3.6 9.5 Z", 1.05);
                }
                else
                {
                    AddStroke("M 3.7 3.0 A 1.6 1.6 0 1 1 3.69 3.0 Z M 3.7 1.1 L 3.7 1.7 M 1.1 4.5 L 1.7 4.5 M 1.9 2.1 L 2.4 2.6", 0.9);
                    AddStroke("M 3.6 9.6 L 8.9 9.6 A 1.8 1.8 0 0 0 9.0 6.0 A 2.4 2.4 0 0 0 4.5 5.6 A 1.9 1.9 0 0 0 3.6 9.6 Z", 1.05);
                }
                break;

            case 3:
                AddStroke("M 3.2 8.8 L 9.0 8.8 A 2.0 2.0 0 0 0 9.1 4.8 A 2.7 2.7 0 0 0 4.0 4.3 A 2.1 2.1 0 0 0 3.2 8.8 Z", 1.05);
                break;

            case 45:
            case 48:
                AddStroke("M 3.2 6.8 L 8.8 6.8 A 1.7 1.7 0 0 0 8.9 3.5 A 2.3 2.3 0 0 0 4.3 3.1 A 1.8 1.8 0 0 0 3.2 6.8 Z", 1.0);
                AddStroke("M 2.2 8.6 L 9.8 8.6 M 3.0 10.3 L 9.0 10.3", 1.0);
                break;

            case >= 51 and <= 57:
            case >= 61 and <= 67:
                AddStroke("M 3.2 7.3 L 8.8 7.3 A 1.8 1.8 0 0 0 8.9 3.8 A 2.4 2.4 0 0 0 4.2 3.3 A 1.9 1.9 0 0 0 3.2 7.3 Z", 1.05);
                AddStroke("M 4.0 8.9 L 3.5 10.5 M 6.2 8.9 L 5.7 10.5 M 8.4 8.9 L 7.9 10.5", 1.0);
                break;

            case >= 80 and <= 82:
                AddStroke("M 3.2 7.1 L 8.8 7.1 A 1.8 1.8 0 0 0 8.9 3.6 A 2.4 2.4 0 0 0 4.2 3.1 A 1.9 1.9 0 0 0 3.2 7.1 Z", 1.05);
                AddStroke("M 3.8 8.6 L 3.1 10.8 M 6.0 8.6 L 5.3 10.8 M 8.2 8.6 L 7.5 10.8", 1.15);
                break;

            case >= 71 and <= 77:
            case 85:
            case 86:
                AddStroke("M 3.2 7.2 L 8.8 7.2 A 1.8 1.8 0 0 0 8.9 3.7 A 2.4 2.4 0 0 0 4.2 3.2 A 1.9 1.9 0 0 0 3.2 7.2 Z", 1.05);
                AddStroke("M 4.0 9.4 L 4.0 9.6 M 6.0 9.8 L 6.0 10.0 M 8.0 9.4 L 8.0 9.6", 1.4);
                break;

            case >= 95 and <= 99:
                AddStroke("M 3.2 7.1 L 8.8 7.1 A 1.8 1.8 0 0 0 8.9 3.6 A 2.4 2.4 0 0 0 4.2 3.1 A 1.9 1.9 0 0 0 3.2 7.1 Z", 1.05);
                AddStroke("M 6.3 7.7 L 5.1 9.4 L 6.5 9.4 L 5.4 11.2", 1.05);
                break;

            default:
                AddStroke("M 3.2 8.8 L 9.0 8.8 A 2.0 2.0 0 0 0 9.1 4.8 A 2.7 2.7 0 0 0 4.0 4.3 A 2.1 2.1 0 0 0 3.2 8.8 Z", 1.05);
                break;
        }

        return canvas;
    }

    public static UIElement BuildFilledSunMarker()
    {
        var sunBrush = new SolidColorBrush(ColorFromHex(0xFFE29C));
        sunBrush.Freeze();
        var canvas = new Canvas { Width = 24, Height = 24 };
        canvas.Effect = new System.Windows.Media.Effects.DropShadowEffect
        {
            Color = ColorFromHex(0xFFC960),
            BlurRadius = 5,
            ShadowDepth = 0,
            Opacity = 0.65,
        };
        var core = new Ellipse { Width = 7.2, Height = 7.2, Fill = sunBrush };
        Canvas.SetLeft(core, 8.4);
        Canvas.SetTop(core, 8.4);
        canvas.Children.Add(core);

        for (int i = 0; i < 8; i++)
        {
            double angle = i * Math.PI / 4.0;
            double x1 = 12 + 5.0 * Math.Cos(angle);
            double y1 = 12 + 5.0 * Math.Sin(angle);
            double x2 = 12 + 7.1 * Math.Cos(angle);
            double y2 = 12 + 7.1 * Math.Sin(angle);
            var ray = new Line
            {
                X1 = x1, Y1 = y1, X2 = x2, Y2 = y2,
                Stroke = sunBrush, StrokeThickness = 1.35,
                StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round,
            };
            canvas.Children.Add(ray);
        }
        return canvas;
    }

    public static UIElement BuildFilledMoonMarker()
    {
        var moonBrush = new SolidColorBrush(ColorFromHex(0xE6E9FF));
        moonBrush.Freeze();
        var canvas = new Canvas { Width = 24, Height = 24 };
        canvas.Effect = new System.Windows.Media.Effects.DropShadowEffect
        {
            Color = ColorFromHex(0xB5BEFF),
            BlurRadius = 5,
            ShadowDepth = 0,
            Opacity = 0.55,
        };
        var moon = new Path
        {
            Data = Geometry.Parse("M 13.6 6.7 A 5.4 5.4 0 1 0 16.5 15.8 A 4.3 4.3 0 1 1 13.6 6.7 Z"),
            Fill = moonBrush,
        };
        canvas.Children.Add(moon);
        return canvas;
    }

    public static Color ColorFromHex(uint hex, byte alpha = 255)
    {
        return Color.FromArgb(alpha, (byte)((hex >> 16) & 0xFF), (byte)((hex >> 8) & 0xFF), (byte)(hex & 0xFF));
    }
}
