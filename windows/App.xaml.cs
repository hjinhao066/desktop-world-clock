using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;
using Forms = System.Windows.Forms;
using Drawing = System.Drawing;

namespace WorldClock;

public partial class App : Application
{
    private CityStore? _store;
    private WeatherService? _weather;
    private WidgetWindow? _widget;
    private SettingsWindow? _settings;
    private Forms.NotifyIcon? _trayIcon;
    private DispatcherTimer? _weatherTimer;
    private Mutex? _singleInstanceMutex;

    [DllImport("kernel32.dll")]
    private static extern bool AttachConsole(int dwProcessId);

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);

        if (e.Args.Length >= 1 && e.Args[0] == "--test")
        {
            AttachConsole(-1);
            string? logPath = e.Args.Length >= 2 ? e.Args[1] : null;
            int failures = WinTests.RunAll(logPath);
            Shutdown(failures == 0 ? 0 : 1);
            return;
        }

        if (e.Args.Length >= 4 && e.Args[0] == "--render")
        {
            AttachConsole(-1);
            RunRenderSnapshot(e.Args);
            Shutdown(0);
            return;
        }

        bool createdNew;
        _singleInstanceMutex = new Mutex(true, "Local\\WorldClockDesktopWidgetSingleInstance", out createdNew);
        if (!createdNew)
        {
            Shutdown(0);
            return;
        }

        _store = new CityStore();
        _weather = new WeatherService();

        _widget = new WidgetWindow(_store, _weather);
        _widget.SettingsRequested += OpenSettings;
        _widget.RefreshWeatherRequested += () => _ = _weather.RefreshAsync(_store.Settings.Cities);
        _widget.QuitRequested += QuitApp;
        _widget.Show();

        SetupTrayIcon();

        _ = _weather.RefreshAsync(_store.Settings.Cities);
        _weatherTimer = new DispatcherTimer { Interval = TimeSpan.FromMinutes(30) };
        _weatherTimer.Tick += (_, _) => _ = _weather.RefreshAsync(_store.Settings.Cities);
        _weatherTimer.Start();

        SystemEvents.PowerModeChanged += OnPowerModeChanged;
    }

    private void OnPowerModeChanged(object sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode == PowerModes.Resume && _store != null && _weather != null)
        {
            Dispatcher.BeginInvoke(async () =>
            {
                await System.Threading.Tasks.Task.Delay(TimeSpan.FromSeconds(5));
                await _weather.RefreshAsync(_store.Settings.Cities);
            });
        }
    }

    private void SetupTrayIcon()
    {
        if (_store == null || _weather == null || _widget == null) return;
        Drawing.Icon? icon = null;
        try
        {
            var exe = Environment.ProcessPath;
            if (!string.IsNullOrEmpty(exe)) icon = Drawing.Icon.ExtractAssociatedIcon(exe);
        }
        catch { }
        icon ??= Drawing.SystemIcons.Application;

        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("Manage Cities & Settings...", null, (_, _) => OpenSettings());
        menu.Items.Add("Refresh Weather", null, (_, _) => _ = _weather.RefreshAsync(_store.Settings.Cities));
        menu.Items.Add("Reset Position", null, (_, _) => _widget.ResetPosition());
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("Quit WorldClock", null, (_, _) => QuitApp());

        _trayIcon = new Forms.NotifyIcon
        {
            Icon = icon,
            Text = "WorldClock Desktop Widget",
            Visible = true,
            ContextMenuStrip = menu,
        };
        _trayIcon.DoubleClick += (_, _) => OpenSettings();
    }

    private void OpenSettings()
    {
        if (_store == null || _weather == null || _widget == null) return;
        if (_settings != null)
        {
            _settings.Show();
            _settings.Activate();
            return;
        }
        _settings = new SettingsWindow(_store, _weather, () => _widget.ResetPosition());
        _settings.Closed += (_, _) => _settings = null;
        _settings.Show();
        _settings.Activate();
    }

    private void QuitApp()
    {
        SystemEvents.PowerModeChanged -= OnPowerModeChanged;
        _weatherTimer?.Stop();
        if (_trayIcon != null)
        {
            _trayIcon.Visible = false;
            _trayIcon.Dispose();
            _trayIcon = null;
        }
        _store?.SaveSync();
        _singleInstanceMutex?.ReleaseMutex();
        _singleInstanceMutex?.Dispose();
        Shutdown(0);
    }

    private static void RunRenderSnapshot(string[] args)
    {
        string outPath = args[1];
        string mode = args[2];
        if (!DateTimeOffset.TryParse(args[3], CultureInfo.InvariantCulture, DateTimeStyles.RoundtripKind, out var date))
        {
            date = DateTimeOffset.Now;
        }
        int offset = args.Length > 4 && int.TryParse(args[4], out var parsedOff) ? parsedOff : 0;

        var tmpFile = Path.Combine(Path.GetTempPath(), $"wc-snap-{Guid.NewGuid():N}.json");
        var store = new CityStore(tmpFile);
        if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("STRESS")))
        {
            store.Settings.Cities.Clear();
            store.Settings.Cities.AddRange([
                new("la", "Los Angeles", "US", "America/Los_Angeles", 34.05, -118.24),
                new("ams", "Amsterdam", "NL", "Europe/Amsterdam", 52.37, 4.90),
                new("sp", "São Paulo", "BR", "America/Sao_Paulo", -23.55, -46.63),
                new("sg", "Singapore", "SG", "Asia/Singapore", 1.35, 103.82),
                new("akl", "Auckland", "NZ", "Pacific/Auckland", -36.85, 174.76),
            ]);
        }
        store.Settings.Offset = CityStore.NormalizeOffset(offset, store.Settings.Cities.Count);
        bool use12h = !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("USE12H"));

        var weather = new WeatherService(load: false);
        if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("COLD")))
        {
            var ds = new[] { -1, 0, 1 }.Select(d => date.AddDays(d).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)).ToList();
            var ranges = new (double lo, double hi)[] { (-23.6, -12.4), (-2, 4), (8, 14), (24, 31), (36, 47) };
            var codes = new[] { 71, 61, 3, 0, 95 };
            for (int i = 0; i < store.Settings.Cities.Count; i++)
            {
                var c = store.Settings.Cities[i];
                var r = ranges[i % ranges.Length];
                weather.Temps[c.Id] = new DailyTemps
                {
                    Dates = ds,
                    MaxC = [r.hi, r.hi, r.hi],
                    MinC = [r.lo, r.lo, r.lo],
                    Code = codes[i % codes.Length],
                };
            }
        }
        else if (string.IsNullOrEmpty(Environment.GetEnvironmentVariable("OFFLINE")))
        {
            System.Threading.Tasks.Task.Run(() => weather.RefreshAsync(store.Settings.Cities)).GetAwaiter().GetResult();
        }

        var surface = new ClockSurface();
        var shown = store.ShownCities();
        surface.RenderState(
            shownCities: shown,
            totalCityCount: store.Settings.Cities.Count,
            temps: weather.Temps,
            now: date,
            use12Hour: use12h,
            showHoverControls: args.Length > 5,
            allowAnimation: false
        );

        var bgColor = mode == "light"
            ? System.Windows.Media.Color.FromRgb(219, 204, 189)
            : System.Windows.Media.Color.FromRgb(77, 84, 107);
        var host = new Border
        {
            Background = new SolidColorBrush(bgColor),
            Padding = new Thickness(24),
            Child = surface,
        };
        host.Measure(new System.Windows.Size(double.PositiveInfinity, double.PositiveInfinity));
        host.Arrange(new Rect(host.DesiredSize));
        host.UpdateLayout();

        const double scale = 2.0;
        var rtb = new RenderTargetBitmap(
            (int)Math.Ceiling(host.ActualWidth * scale),
            (int)Math.Ceiling(host.ActualHeight * scale),
            96 * scale, 96 * scale, PixelFormats.Pbgra32);
        rtb.Render(host);

        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(rtb));
        var dir = Path.GetDirectoryName(Path.GetFullPath(outPath));
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        using (var fs = File.Create(outPath))
        {
            encoder.Save(fs);
        }
        try { if (File.Exists(tmpFile)) File.Delete(tmpFile); } catch { }
        Console.WriteLine($"wrote {outPath}");
    }
}
