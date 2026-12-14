using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using Microsoft.Win32;

namespace WorldClock;

public partial class SettingsWindow : Window
{
    private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string AppRunName = "WorldClock";

    private readonly CityStore _store;
    private readonly WeatherService _weather;
    private readonly CitySearcher _searcher;
    private readonly Action _onResetPosition;
    private readonly List<(City City, Button Button, TextBlock TimeBlock)> _searchRows = [];
    private readonly Action _onStoreChanged;
    private readonly Action _onWeatherUpdated;
    private readonly Action _onSearcherUpdated;

    public SettingsWindow(CityStore store, WeatherService weather, Action onResetPosition)
    {
        _store = store;
        _weather = weather;
        _onResetPosition = onResetPosition;
        _searcher = new CitySearcher(store.Catalog);

        InitializeComponent();

        _onStoreChanged = () => Dispatcher.Invoke(() =>
        {
            Check12Hour.IsChecked = _store.Settings.Use12Hour;
            CheckPinDesktop.IsChecked = _store.Settings.PinToDesktop;
            RefreshSelectedList();
            UpdateSearchRowsInPlace();
        });
        _onWeatherUpdated = () => Dispatcher.Invoke(() => UpdateFooter());
        _onSearcherUpdated = () => Dispatcher.Invoke(RefreshSearchList);

        _store.Changed += _onStoreChanged;
        _weather.Updated += _onWeatherUpdated;
        _searcher.Updated += _onSearcherUpdated;

        Closed += (_, _) =>
        {
            _store.Changed -= _onStoreChanged;
            _weather.Updated -= _onWeatherUpdated;
            _searcher.Updated -= _onSearcherUpdated;
        };

        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape)
            {
                Close();
                e.Handled = true;
            }
        };

        Loaded += (_, _) =>
        {
            Check12Hour.IsChecked = _store.Settings.Use12Hour;
            CheckPinDesktop.IsChecked = _store.Settings.PinToDesktop;
            CheckAutoStart.IsChecked = IsStartupEnabled();
            RefreshSelectedList();
            RefreshSearchList();
            UpdateFooter();
        };
    }

    private void RefreshSelectedList()
    {
        var cities = _store.Settings.Cities;
        SelectedHeader.Text = $"Selected Cities ({cities.Count})";
        SelectedList.Items.Clear();
        var now = DateTimeOffset.Now;

        for (int i = 0; i < cities.Count; i++)
        {
            var city = cities[i];
            var r = SolarMath.Read(city, now, use12Hour: _store.Settings.Use12Hour);

            var row = new Grid { Margin = new Thickness(6, 4, 6, 4) };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var info = new StackPanel();
            info.Children.Add(new TextBlock
            {
                Text = city.Name,
                FontSize = 13,
                FontWeight = FontWeights.Medium,
                TextTrimming = TextTrimming.CharacterEllipsis,
            });
            info.Children.Add(new TextBlock
            {
                Text = $"{r.Time}{(r.AmPm != null ? " " + r.AmPm : "")} · {city.Country}",
                FontSize = 11,
                Foreground = new SolidColorBrush(Color.FromRgb(102, 112, 133)),
                TextTrimming = TextTrimming.CharacterEllipsis,
            });
            Grid.SetColumn(info, 0);
            row.Children.Add(info);

            var btns = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };

            var upBtn = MakeIconButton("↑", "Move up", i > 0, () => _store.MoveCity(city.Id, -1));
            var downBtn = MakeIconButton("↓", "Move down", i < cities.Count - 1, () => _store.MoveCity(city.Id, 1));
            var delBtn = MakeIconButton("✕", cities.Count > 1 ? $"Remove {city.Name}" : "At least 1 city is required",
                cities.Count > 1, () =>
                {
                    _store.RemoveCity(city.Id);
                    _ = _weather.RefreshAsync(_store.Settings.Cities);
                },
                isDanger: cities.Count > 1);

            btns.Children.Add(upBtn);
            btns.Children.Add(downBtn);
            btns.Children.Add(delBtn);
            Grid.SetColumn(btns, 1);
            row.Children.Add(btns);

            SelectedList.Items.Add(new ListBoxItem { Content = row, Focusable = false });
        }
    }

    private void RefreshSearchList()
    {
        if (_searcher.OfflineNote is string note)
        {
            SearchStatusText.Text = note;
            SearchStatusText.Visibility = Visibility.Visible;
        }
        else if (_searcher.IsSearching)
        {
            SearchStatusText.Text = "Searching global cities...";
            SearchStatusText.Visibility = Visibility.Visible;
        }
        else
        {
            SearchStatusText.Visibility = Visibility.Collapsed;
        }

        SearchList.Items.Clear();
        _searchRows.Clear();
        var now = DateTimeOffset.Now;
        var selected = _store.Settings.Cities;

        foreach (var city in _searcher.Results)
        {
            bool added = selected.Any(c => CityStore.IsDuplicate(c, city));
            var r = SolarMath.Read(city, now, use12Hour: _store.Settings.Use12Hour);

            var row = new Grid { Margin = new Thickness(6, 4, 6, 4) };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var info = new StackPanel();
            info.Children.Add(new TextBlock
            {
                Text = city.Name,
                FontSize = 13,
                FontWeight = FontWeights.Medium,
                TextTrimming = TextTrimming.CharacterEllipsis,
            });
            info.Children.Add(new TextBlock
            {
                Text = string.IsNullOrEmpty(city.Country) ? city.TzId : $"{city.Country} · {city.TzId}",
                FontSize = 11,
                Foreground = new SolidColorBrush(Color.FromRgb(102, 112, 133)),
                TextTrimming = TextTrimming.CharacterEllipsis,
            });
            Grid.SetColumn(info, 0);
            row.Children.Add(info);

            var timeBlock = new TextBlock
            {
                Text = $"{r.Time}{(r.AmPm != null ? " " + r.AmPm : "")}",
                FontSize = 12,
                Foreground = new SolidColorBrush(Color.FromRgb(102, 112, 133)),
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(8, 0, 8, 0),
            };
            Typography.SetNumeralAlignment(timeBlock, FontNumeralAlignment.Tabular);
            Grid.SetColumn(timeBlock, 1);
            row.Children.Add(timeBlock);

            var addBtn = new Button
            {
                Width = 28,
                Height = 28,
                FontSize = 14,
                FontWeight = FontWeights.Bold,
                BorderThickness = new Thickness(0),
            };
            ApplyAddButtonState(addBtn, city, added);
            addBtn.Click += (_, _) =>
            {
                _store.AddCity(city);
                _ = _weather.RefreshAsync(_store.Settings.Cities);
            };
            Grid.SetColumn(addBtn, 2);
            row.Children.Add(addBtn);

            _searchRows.Add((city, addBtn, timeBlock));
            SearchList.Items.Add(new ListBoxItem { Content = row, Focusable = false });
        }
    }

    private void UpdateSearchRowsInPlace()
    {
        var now = DateTimeOffset.Now;
        var selected = _store.Settings.Cities;
        foreach (var (city, btn, timeBlock) in _searchRows)
        {
            bool added = selected.Any(c => CityStore.IsDuplicate(c, city));
            var r = SolarMath.Read(city, now, use12Hour: _store.Settings.Use12Hour);
            timeBlock.Text = $"{r.Time}{(r.AmPm != null ? " " + r.AmPm : "")}";
            ApplyAddButtonState(btn, city, added);
        }
    }

    private static void ApplyAddButtonState(Button btn, City city, bool added)
    {
        btn.Content = added ? "✓" : "+";
        btn.IsEnabled = !added;
        btn.ToolTip = added ? "Already added" : $"Add {city.Name}";
        btn.Background = added ? new SolidColorBrush(Color.FromRgb(234, 236, 240)) : new SolidColorBrush(Color.FromRgb(37, 99, 235));
        btn.Foreground = added ? new SolidColorBrush(Color.FromRgb(102, 112, 133)) : Brushes.White;
        btn.Cursor = added ? Cursors.Arrow : Cursors.Hand;
    }

    private static Button MakeIconButton(string text, string tooltip, bool enabled, Action onClick, bool isDanger = false)
    {
        var btn = new Button
        {
            Content = text,
            Width = 24,
            Height = 24,
            Margin = new Thickness(2, 0, 0, 0),
            IsEnabled = enabled,
            ToolTip = tooltip,
            Background = Brushes.Transparent,
            BorderThickness = new Thickness(0),
            Foreground = !enabled
                ? new SolidColorBrush(Color.FromRgb(208, 213, 221))
                : isDanger ? new SolidColorBrush(Color.FromRgb(220, 38, 38)) : new SolidColorBrush(Color.FromRgb(71, 84, 103)),
            Cursor = enabled ? Cursors.Hand : Cursors.Arrow,
        };
        btn.Click += (_, _) => onClick();
        return btn;
    }

    private void UpdateFooter(string? overrideMessage = null)
    {
        if (overrideMessage != null)
        {
            FooterStatusText.Text = overrideMessage;
            FooterStatusText.Foreground = new SolidColorBrush(Color.FromRgb(71, 84, 103));
            FooterStatusText.Visibility = Visibility.Visible;
            return;
        }
        if (_weather.IsLoading)
        {
            FooterStatusText.Text = "Updating weather...";
            FooterStatusText.Foreground = new SolidColorBrush(Color.FromRgb(102, 112, 133));
            FooterStatusText.Visibility = Visibility.Visible;
        }
        else if (_weather.LastError is string err)
        {
            FooterStatusText.Text = $"Weather update failed: {err}";
            FooterStatusText.Foreground = new SolidColorBrush(Color.FromRgb(217, 119, 6));
            FooterStatusText.Visibility = Visibility.Visible;
        }
        else if (_weather.LastUpdated is DateTimeOffset ts)
        {
            FooterStatusText.Text = $"Weather updated at {ts:t}";
            FooterStatusText.Foreground = new SolidColorBrush(Color.FromRgb(102, 112, 133));
            FooterStatusText.Visibility = Visibility.Visible;
        }
        else
        {
            FooterStatusText.Visibility = Visibility.Collapsed;
        }
    }

    private void OnSearchChanged(object sender, TextChangedEventArgs e)
    {
        string q = SearchBox.Text ?? "";
        SearchPlaceholder.Visibility = string.IsNullOrEmpty(q) ? Visibility.Visible : Visibility.Collapsed;
        ClearSearchBtn.Visibility = string.IsNullOrEmpty(q) ? Visibility.Collapsed : Visibility.Visible;
        _searcher.Search(q);
    }

    private void OnClearSearchClick(object sender, RoutedEventArgs e)
    {
        SearchBox.Text = "";
        SearchBox.Focus();
    }

    private void OnResetCitiesClick(object sender, RoutedEventArgs e)
    {
        _store.ResetToDefaults();
        _ = _weather.RefreshAsync(_store.Settings.Cities);
    }

    private void OnToggle12Hour(object sender, RoutedEventArgs e) => _store.SetUse12Hour(Check12Hour.IsChecked == true);
    private void OnTogglePin(object sender, RoutedEventArgs e) => _store.SetPinToDesktop(CheckPinDesktop.IsChecked == true);

    private void OnToggleStartup(object sender, RoutedEventArgs e)
    {
        bool enable = CheckAutoStart.IsChecked == true;
        SetStartupEnabled(enable);
        CheckAutoStart.IsChecked = IsStartupEnabled();
    }

    private void OnRefreshWeather(object sender, RoutedEventArgs e) => _ = _weather.RefreshAsync(_store.Settings.Cities);
    private void OnResetPosition(object sender, RoutedEventArgs e) => _onResetPosition();
    private void OnDone(object sender, RoutedEventArgs e) => Close();

    private void OnCreateShortcut(object sender, RoutedEventArgs e)
    {
        try
        {
            CreateDesktopShortcut();
            UpdateFooter("Desktop shortcut created.");
        }
        catch (Exception ex)
        {
            UpdateFooter($"Could not create shortcut: {ex.Message}");
        }
    }

    private static string ExecutablePath() =>
        Environment.ProcessPath
        ?? Process.GetCurrentProcess().MainModule?.FileName
        ?? throw new InvalidOperationException("Cannot locate executable path");

    public static bool IsStartupEnabled()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, false);
            return key?.GetValue(AppRunName) is string s && !string.IsNullOrWhiteSpace(s);
        }
        catch { return false; }
    }

    public static void SetStartupEnabled(bool enable)
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, true) ?? Registry.CurrentUser.CreateSubKey(RunKeyPath);
            if (enable)
                key?.SetValue(AppRunName, $"\"{ExecutablePath()}\"");
            else
                key?.DeleteValue(AppRunName, false);
        }
        catch { }
    }

    public static void CreateDesktopShortcut()
    {
        var desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
        var linkPath = Path.Combine(desktop, "WorldClock.lnk");
        var exePath = ExecutablePath();
        var workDir = Path.GetDirectoryName(exePath) ?? "";

        var shellType = Type.GetTypeFromProgID("WScript.Shell")
            ?? throw new InvalidOperationException("WScript.Shell unavailable");
        dynamic shell = Activator.CreateInstance(shellType)!;
        dynamic shortcut = shell.CreateShortcut(linkPath);
        shortcut.TargetPath = exePath;
        shortcut.WorkingDirectory = workDir;
        shortcut.IconLocation = $"{exePath},0";
        shortcut.Description = "WorldClock Desktop Widget";
        shortcut.Save();
        Marshal.FinalReleaseComObject(shortcut);
        Marshal.FinalReleaseComObject(shell);
    }
}
