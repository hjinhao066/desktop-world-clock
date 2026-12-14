using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;

namespace WorldClock;

public partial class WidgetWindow : Window
{
    private readonly CityStore _store;
    private readonly WeatherService _weather;
    private readonly ClockSurface _surface = new();
    private readonly DispatcherTimer _clockTimer;
    private readonly DispatcherTimer _hoverHideTimer;
    private bool _hovering;
    private bool _recentlyPaged;
    private int _lastMinute = -1;
    private IntPtr _hwnd;
    private double _wheelAccum = 0;
    private DateTime _lastWheelUtc = DateTime.MinValue;

    public event Action? SettingsRequested;
    public event Action? RefreshWeatherRequested;
    public event Action? QuitRequested;

    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_TOOLWINDOW = 0x00000080;
    private const int WS_EX_NOACTIVATE = 0x08000000;
    private static readonly IntPtr HWND_BOTTOM = new(1);
    private const uint SWP_NOSIZE = 0x0001;
    private const uint SWP_NOMOVE = 0x0002;
    private const uint SWP_NOACTIVATE = 0x0010;
    private const int WM_MOUSEHWHEEL = 0x020E;

    [DllImport("user32.dll", SetLastError = true)]
    private static extern int GetWindowLong(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int X, int Y, int cx, int cy, uint uFlags);

    public WidgetWindow(CityStore store, WeatherService weather)
    {
        _store = store;
        _weather = weather;
        InitializeComponent();

        ShadowHost.Children.Add(_surface);

        _surface.PreviousRequested += () => PageBy(-1);
        _surface.NextRequested += () => PageBy(1);
        _surface.SettingsRequested += () => SettingsRequested?.Invoke();

        _store.Changed += () => Dispatcher.Invoke(RefreshUI);
        _weather.Updated += () => Dispatcher.Invoke(RefreshUI);

        _clockTimer = new DispatcherTimer(DispatcherPriority.Normal) { Interval = TimeSpan.FromSeconds(1) };
        _clockTimer.Tick += (_, _) =>
        {
            int minute = DateTimeOffset.Now.Minute;
            if (minute != _lastMinute)
            {
                _lastMinute = minute;
                RefreshUI();
            }
        };

        _hoverHideTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1.4) };
        _hoverHideTimer.Tick += (_, _) =>
        {
            _hoverHideTimer.Stop();
            _recentlyPaged = false;
            RefreshUI();
        };

        SourceInitialized += OnSourceInitialized;
        Loaded += (_, _) =>
        {
            RestorePosition();
            ApplyPinMode();
            RefreshUI();
            _clockTimer.Start();
        };

        MouseEnter += (_, _) => { _hovering = true; RefreshUI(); };
        MouseLeave += (_, _) => { _hovering = false; RefreshUI(); };
        MouseLeftButtonDown += OnDragMove;
        MouseRightButtonUp += OnRightClick;
        PreviewMouseWheel += OnMouseWheel;
        StateChanged += OnStateChanged;
        Activated += (_, _) => { if (_store.Settings.PinToDesktop) SendToBottom(); };
    }

    private void OnSourceInitialized(object? sender, EventArgs e)
    {
        _hwnd = new WindowInteropHelper(this).Handle;
        int exStyle = GetWindowLong(_hwnd, GWL_EXSTYLE);
        SetWindowLong(_hwnd, GWL_EXSTYLE, exStyle | WS_EX_TOOLWINDOW);

        var source = HwndSource.FromHwnd(_hwnd);
        source?.AddHook(WndProc);
        ApplyPinMode();
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == WM_MOUSEHWHEEL)
        {
            short delta = (short)((wParam.ToInt64() >> 16) & 0xFFFF);
            if (delta != 0)
            {
                HandleWheelDelta(delta, invert: false);
                handled = true;
            }
        }
        return IntPtr.Zero;
    }

    private void HandleWheelDelta(double delta, bool invert)
    {
        if (_store.Settings.Cities.Count <= CityStore.VisibleColumns) return;
        var now = DateTime.UtcNow;
        if ((now - _lastWheelUtc).TotalMilliseconds > 260) _wheelAccum = 0;
        _lastWheelUtc = now;
        _wheelAccum += delta;
        if (Math.Abs(_wheelAccum) >= 60)
        {
            int dir = _wheelAccum > 0 ? 1 : -1;
            if (invert) dir = -dir;
            _wheelAccum = 0;
            PageBy(dir);
        }
    }

    private void OnStateChanged(object? sender, EventArgs e)
    {
        // Prevent Win+D from hiding a desktop-pinned widget
        if (_store.Settings.PinToDesktop && WindowState == WindowState.Minimized)
        {
            WindowState = WindowState.Normal;
            SendToBottom();
        }
    }

    public void ApplyPinMode()
    {
        if (_store.Settings.PinToDesktop)
        {
            Topmost = false;
            SendToBottom();
        }
        else
        {
            Topmost = true;
        }
    }

    private void SendToBottom()
    {
        if (_hwnd != IntPtr.Zero)
        {
            SetWindowPos(_hwnd, HWND_BOTTOM, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
        }
    }

    private Rect ScreenWorkingAreaDip(System.Windows.Forms.Screen screen)
    {
        var wa = screen.WorkingArea;
        var source = PresentationSource.FromVisual(this);
        if (source?.CompositionTarget != null)
        {
            var m = source.CompositionTarget.TransformFromDevice;
            var tl = m.Transform(new Point(wa.Left, wa.Top));
            var br = m.Transform(new Point(wa.Right, wa.Bottom));
            return new Rect(tl, br);
        }
        var dpi = VisualTreeHelper.GetDpi(this);
        double sx = dpi.DpiScaleX > 0 ? dpi.DpiScaleX : 1.0;
        double sy = dpi.DpiScaleY > 0 ? dpi.DpiScaleY : 1.0;
        return new Rect(wa.Left / sx, wa.Top / sy, wa.Width / sx, wa.Height / sy);
    }

    private Point ClampToNearestScreen(double left, double top, double width, double height)
    {
        var candidate = new Rect(left, top, width, height);
        Rect? target = null;
        double bestOverlap = 0;

        foreach (var screen in System.Windows.Forms.Screen.AllScreens)
        {
            var wa = ScreenWorkingAreaDip(screen);
            var inter = Rect.Intersect(wa, candidate);
            if (!inter.IsEmpty)
            {
                double area = inter.Width * inter.Height;
                if (area > bestOverlap)
                {
                    bestOverlap = area;
                    target = wa;
                }
            }
        }

        if (target is null)
        {
            var primary = System.Windows.Forms.Screen.PrimaryScreen;
            target = primary != null ? ScreenWorkingAreaDip(primary) : SystemParameters.WorkArea;
        }

        var bounds = target.Value;
        double clampedX = Math.Min(Math.Max(left, bounds.Left), Math.Max(bounds.Left, bounds.Right - width));
        double clampedY = Math.Min(Math.Max(top, bounds.Top), Math.Max(bounds.Top, bounds.Bottom - height));
        return new Point(clampedX, clampedY);
    }

    public void RestorePosition()
    {
        var workArea = SystemParameters.WorkArea;
        double cardW = GridMetrics.CardWidth(_store.ShownCities().Count) + 28;
        double cardH = GridMetrics.Height + 28;

        double left = workArea.Left + Math.Max(24, (workArea.Width - cardW) * 0.25);
        double top = workArea.Top + 60;

        if (_store.Settings.OriginX is double sx && _store.Settings.OriginY is double sy)
        {
            var candidate = new Rect(sx, sy, cardW, cardH);
            bool visibleOnAnyScreen = false;
            foreach (var screen in System.Windows.Forms.Screen.AllScreens)
            {
                if (ScreenWorkingAreaDip(screen).IntersectsWith(candidate))
                {
                    visibleOnAnyScreen = true;
                    break;
                }
            }
            if (visibleOnAnyScreen)
            {
                var clamped = ClampToNearestScreen(sx, sy, cardW, cardH);
                left = clamped.X;
                top = clamped.Y;
            }
        }

        Left = left;
        Top = top;
    }

    public void ResetPosition()
    {
        var workArea = SystemParameters.WorkArea;
        double cardW = GridMetrics.CardWidth(_store.ShownCities().Count) + 28;
        Left = workArea.Left + Math.Max(24, (workArea.Width - cardW) * 0.25);
        Top = workArea.Top + 60;
        _store.SetOrigin(Left, Top);
        Show();
        ApplyPinMode();
    }

    public void RefreshUI()
    {
        var shown = _store.ShownCities();
        _lastMinute = DateTimeOffset.Now.Minute;
        _surface.RenderState(
            shownCities: shown,
            totalCityCount: _store.Settings.Cities.Count,
            temps: _weather.Temps,
            now: DateTimeOffset.Now,
            use12Hour: _store.Settings.Use12Hour,
            showHoverControls: _hovering || _recentlyPaged,
            allowAnimation: true
        );
        if (IsLoaded)
        {
            double cardW = GridMetrics.CardWidth(shown.Count) + 28;
            double cardH = GridMetrics.Height + 28;
            var clamped = ClampToNearestScreen(Left, Top, cardW, cardH);
            if (Math.Abs(clamped.X - Left) > 0.5 || Math.Abs(clamped.Y - Top) > 0.5)
            {
                Left = clamped.X;
                Top = clamped.Y;
            }
        }
        ApplyPinMode();
    }

    private void PageBy(int delta)
    {
        if (_store.Settings.Cities.Count <= CityStore.VisibleColumns) return;
        _recentlyPaged = true;
        _hoverHideTimer.Stop();
        _hoverHideTimer.Start();
        _store.ShiftOffset(delta);
    }

    private void OnDragMove(object sender, MouseButtonEventArgs e)
    {
        if (e.ChangedButton != MouseButton.Left) return;
        try
        {
            DragMove();
            _store.SetOrigin(Left, Top);
            if (_store.Settings.PinToDesktop) SendToBottom();
        }
        catch { }
    }

    private void OnMouseWheel(object sender, MouseWheelEventArgs e)
    {
        if (_store.Settings.Cities.Count <= CityStore.VisibleColumns) return;
        if (e.Delta != 0)
        {
            HandleWheelDelta(e.Delta, invert: true);
            e.Handled = true;
        }
    }

    private void OnRightClick(object sender, MouseButtonEventArgs e)
    {
        var menu = new ContextMenu();

        var manageItem = new MenuItem { Header = "Manage Cities & Settings..." };
        manageItem.Click += (_, _) => SettingsRequested?.Invoke();
        menu.Items.Add(manageItem);

        var refreshItem = new MenuItem { Header = "Refresh Weather" };
        refreshItem.Click += (_, _) => RefreshWeatherRequested?.Invoke();
        menu.Items.Add(refreshItem);

        menu.Items.Add(new Separator());

        var pinItem = new MenuItem { Header = "Pin to Desktop", IsCheckable = true, IsChecked = _store.Settings.PinToDesktop };
        pinItem.Click += (_, _) =>
        {
            _store.SetPinToDesktop(!_store.Settings.PinToDesktop);
            ApplyPinMode();
        };
        menu.Items.Add(pinItem);

        var fmtItem = new MenuItem { Header = "12-Hour Clock", IsCheckable = true, IsChecked = _store.Settings.Use12Hour };
        fmtItem.Click += (_, _) => _store.SetUse12Hour(!_store.Settings.Use12Hour);
        menu.Items.Add(fmtItem);

        var resetItem = new MenuItem { Header = "Reset Position" };
        resetItem.Click += (_, _) => ResetPosition();
        menu.Items.Add(resetItem);

        menu.Items.Add(new Separator());

        var quitItem = new MenuItem { Header = "Quit WorldClock" };
        quitItem.Click += (_, _) => QuitRequested?.Invoke();
        menu.Items.Add(quitItem);

        menu.IsOpen = true;
        e.Handled = true;
    }
}
