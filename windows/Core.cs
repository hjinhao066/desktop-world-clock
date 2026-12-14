using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Reflection;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading;
using System.Threading.Tasks;

namespace WorldClock;

public sealed record City(
    [property: JsonPropertyName("id")] string Id,
    [property: JsonPropertyName("name")] string Name,
    [property: JsonPropertyName("country")] string Country,
    [property: JsonPropertyName("tz")] string TzId,
    [property: JsonPropertyName("lat")] double Lat,
    [property: JsonPropertyName("lon")] double Lon,
    [property: JsonPropertyName("aliases")] List<string>? Aliases = null
)
{
    [JsonIgnore]
    public TimeZoneInfo TimeZone => TimeZoneHelper.Resolve(TzId);
}

public static class TimeZoneHelper
{
    public static TimeZoneInfo Resolve(string tzId)
    {
        if (string.IsNullOrWhiteSpace(tzId)) return TimeZoneInfo.Utc;
        try
        {
            return TimeZoneInfo.FindSystemTimeZoneById(tzId);
        }
        catch
        {
            if (TimeZoneInfo.TryConvertIanaIdToWindowsId(tzId, out var winId))
            {
                try { return TimeZoneInfo.FindSystemTimeZoneById(winId); } catch { }
            }
            return TimeZoneInfo.Utc;
        }
    }
}

public sealed class AppSettings
{
    [JsonPropertyName("version")] public int Version { get; set; } = 1;
    [JsonPropertyName("cities")] public List<City> Cities { get; set; } = DefaultCities.CreateDefaultList();
    [JsonPropertyName("offset")] public int Offset { get; set; } = 0;
    [JsonPropertyName("use12Hour")] public bool Use12Hour { get; set; } = false;
    [JsonPropertyName("pinToDesktop")] public bool PinToDesktop { get; set; } = true;
    [JsonPropertyName("originX")] public double? OriginX { get; set; }
    [JsonPropertyName("originY")] public double? OriginY { get; set; }
}

public static class DefaultCities
{
    public static List<City> CreateDefaultList() =>
    [
        new("ny", "New York", "United States", "America/New_York", 40.71, -74.01, ["NYC", "纽约"]),
        new("ldn", "London", "United Kingdom", "Europe/London", 51.51, -0.13, ["UK", "伦敦"]),
        new("dxb", "Dubai", "UAE", "Asia/Dubai", 25.20, 55.27, ["迪拜"]),
        new("bj", "Beijing", "China", "Asia/Shanghai", 39.90, 116.40, ["北京"]),
        new("syd", "Sydney", "Australia", "Australia/Sydney", -33.87, 151.21, ["悉尼"]),
    ];

    public static List<City> LoadCatalog()
    {
        try
        {
            var asm = Assembly.GetExecutingAssembly();
            using var stream = asm.GetManifestResourceStream("WorldClock.cities-catalog.json");
            if (stream != null)
            {
                var loaded = JsonSerializer.Deserialize<List<City>>(stream);
                if (loaded is { Count: > 0 }) return loaded;
            }
        }
        catch { }

        var diskCandidates = new[]
        {
            Path.Combine(AppContext.BaseDirectory, "cities-catalog.json"),
            Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "shared", "cities-catalog.json")),
            Path.Combine(Directory.GetCurrentDirectory(), "shared", "cities-catalog.json"),
        };
        foreach (var path in diskCandidates)
        {
            try
            {
                if (File.Exists(path))
                {
                    var loaded = JsonSerializer.Deserialize<List<City>>(File.ReadAllText(path));
                    if (loaded is { Count: > 0 }) return loaded;
                }
            }
            catch { }
        }
        return CreateDefaultList();
    }

    public static List<City> SearchLocal(string rawQuery, IReadOnlyList<City> catalog)
    {
        var q = (rawQuery ?? "").Trim().ToLowerInvariant();
        if (q.Length == 0) return catalog.ToList();
        return catalog.Where(c =>
            c.Name.Contains(q, StringComparison.OrdinalIgnoreCase) ||
            c.Country.Contains(q, StringComparison.OrdinalIgnoreCase) ||
            c.TzId.Contains(q, StringComparison.OrdinalIgnoreCase) ||
            (c.Aliases?.Any(a => a.Contains(q, StringComparison.OrdinalIgnoreCase)) ?? false)
        ).ToList();
    }
}

public sealed class CityStore
{
    public const int VisibleColumns = 5;
    private static readonly JsonSerializerOptions JsonOpts = new() { WriteIndented = true };
    private readonly string _filePath;
    private readonly object _lock = new();

    public AppSettings Settings { get; private set; }
    public IReadOnlyList<City> Catalog { get; }

    public event Action? Changed;

    public static string DefaultStoragePath()
    {
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return Path.Combine(appData, "WorldClock", "settings.json");
    }

    public CityStore(string? filePath = null, IReadOnlyList<City>? catalog = null)
    {
        _filePath = filePath ?? DefaultStoragePath();
        Catalog = catalog ?? DefaultCities.LoadCatalog();
        Settings = LoadOrRecover(_filePath);
    }

    private static AppSettings LoadOrRecover(string path)
    {
        if (File.Exists(path))
        {
            try
            {
                var json = File.ReadAllText(path);
                var decoded = JsonSerializer.Deserialize<AppSettings>(json);
                if (decoded != null && decoded.Cities is { Count: > 0 })
                {
                    decoded.Offset = NormalizeOffset(decoded.Offset, decoded.Cities.Count);
                    return decoded;
                }
                BackupCorrupt(path);
            }
            catch
            {
                BackupCorrupt(path);
            }
        }
        return new AppSettings();
    }

    private static void BackupCorrupt(string path)
    {
        try
        {
            var bad = path + ".bad";
            if (File.Exists(bad)) File.Delete(bad);
            File.Move(path, bad);
        }
        catch { }
    }

    public static int NormalizeOffset(int offset, int count)
    {
        if (count <= VisibleColumns) return 0;
        return ((offset % count) + count) % count;
    }

    public List<City> ShownCities()
    {
        lock (_lock)
        {
            var list = Settings.Cities;
            if (list.Count == 0) return [];
            if (list.Count <= VisibleColumns) return list.ToList();
            var res = new List<City>(VisibleColumns);
            for (int i = 0; i < VisibleColumns; i++)
            {
                res.Add(list[(Settings.Offset + i).Mod(list.Count)]);
            }
            return res;
        }
    }

    public void SaveSync()
    {
        string json;
        lock (_lock)
        {
            json = JsonSerializer.Serialize(Settings, JsonOpts);
        }
        WriteAtomically(_filePath, json);
    }

    public void Save()
    {
        SaveSync();
    }

    private static void WriteAtomically(string path, string content)
    {
        try
        {
            var dir = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            var tmp = Path.Combine(dir ?? ".", $".{Path.GetFileName(path)}.tmp-{Guid.NewGuid():N}");
            File.WriteAllText(tmp, content);
            File.Move(tmp, path, overwrite: true);
        }
        catch { }
    }

    public static bool IsDuplicate(City a, City b)
    {
        if (string.Equals(a.Id, b.Id, StringComparison.Ordinal)) return true;
        return string.Equals(a.Name, b.Name, StringComparison.OrdinalIgnoreCase)
            && Math.Abs(a.Lat - b.Lat) < 0.05
            && Math.Abs(a.Lon - b.Lon) < 0.05;
    }

    public void AddCity(City city)
    {
        lock (_lock)
        {
            if (Settings.Cities.Any(c => IsDuplicate(c, city))) return;
            Settings.Cities.Add(city);
            Settings.Offset = NormalizeOffset(Settings.Offset, Settings.Cities.Count);
        }
        Save();
        Changed?.Invoke();
    }

    public void RemoveCity(string id)
    {
        lock (_lock)
        {
            if (Settings.Cities.Count <= 1) return;
            Settings.Cities.RemoveAll(c => c.Id == id);
            Settings.Offset = NormalizeOffset(Settings.Offset, Settings.Cities.Count);
        }
        Save();
        Changed?.Invoke();
    }

    public void MoveCity(string id, int delta)
    {
        lock (_lock)
        {
            var idx = Settings.Cities.FindIndex(c => c.Id == id);
            if (idx < 0) return;
            var target = idx + delta;
            if (target < 0 || target >= Settings.Cities.Count) return;
            (Settings.Cities[idx], Settings.Cities[target]) = (Settings.Cities[target], Settings.Cities[idx]);
        }
        Save();
        Changed?.Invoke();
    }

    public void ResetToDefaults()
    {
        lock (_lock)
        {
            Settings.Cities = DefaultCities.CreateDefaultList();
            Settings.Offset = 0;
        }
        Save();
        Changed?.Invoke();
    }

    public void ShiftOffset(int delta)
    {
        lock (_lock)
        {
            if (Settings.Cities.Count <= VisibleColumns) return;
            Settings.Offset = (Settings.Offset + delta).Mod(Settings.Cities.Count);
        }
        Save();
        Changed?.Invoke();
    }

    public void SetUse12Hour(bool value)
    {
        lock (_lock) { Settings.Use12Hour = value; }
        Save();
        Changed?.Invoke();
    }

    public void SetPinToDesktop(bool value)
    {
        lock (_lock) { Settings.PinToDesktop = value; }
        Save();
        Changed?.Invoke();
    }

    public void SetOrigin(double x, double y)
    {
        lock (_lock)
        {
            Settings.OriginX = x;
            Settings.OriginY = y;
        }
        Save();
    }
}

public enum SkyPhase { Day, Sunrise, Sunset, Night }

public sealed record Reading(
    string Time,
    string? AmPm,
    string Date,
    int DayShift,
    double Hour,
    double Elevation
)
{
    public string DayLabel => DayShift switch
    {
        0 => "Today",
        1 => "Tomorrow",
        -1 => "Yesterday",
        > 0 => $"+{DayShift} days",
        _ => $"{DayShift} days",
    };
}

public static class SolarMath
{
    public static double SolarElevation(double lat, double lon, DateTimeOffset at)
    {
        const double rad = Math.PI / 180.0;
        double unix = at.ToUnixTimeMilliseconds() / 1000.0;
        double d = unix / 86400.0 + 2440587.5 - 2451545.0;
        double g = (357.529 + 0.98560028 * d) * rad;
        double q = 280.459 + 0.98564736 * d;
        double l = (q + 1.915 * Math.Sin(g) + 0.020 * Math.Sin(2 * g)) * rad;
        double e = (23.439 - 0.00000036 * d) * rad;
        double ra = Math.Atan2(Math.Cos(e) * Math.Sin(l), Math.Cos(l)) / rad;
        double dec = Math.Asin(Math.Sin(e) * Math.Sin(l));
        double gmst = (18.697374558 + 24.06570982441908 * d) % 24.0;
        double ha = ((gmst * 15.0 + lon - ra) % 360.0) * rad;
        double sinAlt = Math.Clamp(Math.Sin(lat * rad) * Math.Sin(dec) + Math.Cos(lat * rad) * Math.Cos(dec) * Math.Cos(ha), -1.0, 1.0);
        double alt = Math.Asin(sinAlt);
        return alt / rad;
    }

    public static Reading Read(City city, DateTimeOffset at, TimeZoneInfo? localTz = null, bool use12Hour = false)
    {
        localTz ??= TimeZoneInfo.Local;
        var there = TimeZoneInfo.ConvertTime(at, city.TimeZone);
        var local = TimeZoneInfo.ConvertTime(at, localTz);

        int dayShift = (new DateTime(there.Year, there.Month, there.Day) - new DateTime(local.Year, local.Month, local.Day)).Days;
        int h = there.Hour;
        int m = there.Minute;

        string timeStr;
        string? ampm;
        if (use12Hour)
        {
            int h12 = h % 12 == 0 ? 12 : h % 12;
            timeStr = $"{h12}:{m:D2}";
            ampm = h < 12 ? "AM" : "PM";
        }
        else
        {
            timeStr = $"{h:D2}:{m:D2}";
            ampm = null;
        }

        return new Reading(
            Time: timeStr,
            AmPm: ampm,
            Date: $"{there.Month}/{there.Day}",
            DayShift: dayShift,
            Hour: h + m / 60.0,
            Elevation: SolarElevation(city.Lat, city.Lon, at)
        );
    }

    public static SkyPhase Phase(Reading r)
    {
        if (r.Elevation >= 4) return SkyPhase.Day;
        if (r.Elevation >= -6) return r.Hour < 12 ? SkyPhase.Sunrise : SkyPhase.Sunset;
        return SkyPhase.Night;
    }

    public static double CurveY(double elevation)
    {
        const double rad = Math.PI / 180.0;
        if (elevation >= 0)
            return GridMetrics.Horizon - GridMetrics.UpAmp * Math.Sin(Math.Min(elevation, 90.0) * rad);
        return GridMetrics.Horizon + GridMetrics.DownAmp * Math.Pow(Math.Min(1.0, -elevation / 50.0), 0.75);
    }
}

public static class GridMetrics
{
    public const double Col = 94;
    public const double Height = 164;
    public const double Radius = 20;
    public const double Pad = 11;

    public const double NameTop = 11, NameH = 14;
    public const double TimeTop = 23, TimeH = 30;
    public const double DateTop = 51, DateH = 11;
    public const double Horizon = 90;
    public const double UpAmp = 19;
    public const double DownAmp = 11;
    public const double BarY = 112, BarH = 4;
    public const double CTop = 123, CH = 15;
    public const double FTop = 139, FH = 12;

    public static double CardWidth(int visibleCount)
    {
        int cols = Math.Max(1, Math.Min(CityStore.VisibleColumns, visibleCount));
        return Col * cols;
    }
}

public static class TempScale
{
    public const double Lo = -20.0, Hi = 40.0;
    public static readonly (double Temp, uint Color)[] Stops =
    [
        (-20, 0x7C7CF2), (-8, 0x4F9BF5), (3, 0x45C6C8), (13, 0x8FD45E),
        (22, 0xF2C94C), (30, 0xF29A4A), (40, 0xEB5A57),
    ];

    public static double Pos(double c) => Math.Max(0.0, Math.Min(1.0, (c - Lo) / (Hi - Lo)));

    public static uint MixRgb(uint a, uint b, double t)
    {
        t = Math.Max(0.0, Math.Min(1.0, t));
        double ar = (a >> 16) & 0xFF, ag = (a >> 8) & 0xFF, ab = a & 0xFF;
        double br = (b >> 16) & 0xFF, bg = (b >> 8) & 0xFF, bb = b & 0xFF;
        uint r = (uint)Math.Round(ar + (br - ar) * t);
        uint g = (uint)Math.Round(ag + (bg - ag) * t);
        uint bl = (uint)Math.Round(ab + (bb - ab) * t);
        return (r << 16) | (g << 8) | bl;
    }

    public static uint ColorAt(double c)
    {
        if (c <= Stops[0].Temp) return Stops[0].Color;
        for (int i = 1; i < Stops.Length; i++)
        {
            if (c <= Stops[i].Temp)
            {
                var (a, ca) = Stops[i - 1];
                var (b, cb) = Stops[i];
                return MixRgb(ca, cb, (c - a) / (b - a));
            }
        }
        return Stops[^1].Color;
    }

    public static List<(double Location, uint Color)> GradientStops(double low, double high)
    {
        if (high <= low + 0.01)
            return [(0.0, ColorAt(low)), (1.0, ColorAt(high))];
        var list = new List<(double, uint)> { (0.0, ColorAt(low)) };
        foreach (var (t, _) in Stops)
        {
            if (t > low && t < high)
                list.Add(((t - low) / (high - low), ColorAt(t)));
        }
        list.Add((1.0, ColorAt(high)));
        return list;
    }

    public static double Fahrenheit(double c) => c * 9.0 / 5.0 + 32.0;

    public static string LowHigh((double Low, double High)? t, Func<double, double>? conv = null)
    {
        if (t is null) return "– / –";
        conv ??= static x => x;
        return $"{Math.Round(conv(t.Value.Low)):0}° / {Math.Round(conv(t.Value.High)):0}°";
    }
}

public sealed class DailyTemps
{
    [JsonPropertyName("dates")] public List<string> Dates { get; set; } = [];
    [JsonPropertyName("maxC")] public List<double> MaxC { get; set; } = [];
    [JsonPropertyName("minC")] public List<double> MinC { get; set; } = [];
    [JsonPropertyName("code")] public int? Code { get; set; }

    public (double Low, double High)? Today(TimeZoneInfo tz, DateTimeOffset at)
    {
        var there = TimeZoneInfo.ConvertTime(at, tz);
        string key = there.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        int i = Dates.IndexOf(key);
        if (i < 0 || i >= MaxC.Count || i >= MinC.Count) return null;
        if (double.IsNaN(MaxC[i]) || double.IsNaN(MinC[i])) return null;
        return (MinC[i], MaxC[i]);
    }
}

public static class WeatherCodec
{
    private sealed class OpenMeteoResp
    {
        [JsonPropertyName("daily")] public DailyPart? Daily { get; set; }
        [JsonPropertyName("current")] public CurrentPart? Current { get; set; }
    }

    private sealed class DailyPart
    {
        [JsonPropertyName("time")] public List<string>? Time { get; set; }
        [JsonPropertyName("temperature_2m_max")] public List<double?>? Max { get; set; }
        [JsonPropertyName("temperature_2m_min")] public List<double?>? Min { get; set; }
    }

    private sealed class CurrentPart
    {
        [JsonPropertyName("weather_code")] public int? WeatherCode { get; set; }
    }

    public static Dictionary<string, DailyTemps>? Decode(string json, IReadOnlyList<City> cities)
    {
        if (string.IsNullOrWhiteSpace(json)) return null;
        List<OpenMeteoResp>? list = null;
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind == JsonValueKind.Array)
            {
                list = JsonSerializer.Deserialize<List<OpenMeteoResp>>(json);
            }
            else if (doc.RootElement.ValueKind == JsonValueKind.Object)
            {
                var one = JsonSerializer.Deserialize<OpenMeteoResp>(json);
                if (one != null) list = [one];
            }
        }
        catch
        {
            return null;
        }

        if (list == null || list.Count != cities.Count) return null;
        var outMap = new Dictionary<string, DailyTemps>();
        for (int i = 0; i < cities.Count; i++)
        {
            var r = list[i];
            if (r.Daily?.Time == null || r.Daily.Max == null || r.Daily.Min == null) return null;
            outMap[cities[i].Id] = new DailyTemps
            {
                Dates = r.Daily.Time,
                MaxC = r.Daily.Max.Select(v => v ?? double.NaN).ToList(),
                MinC = r.Daily.Min.Select(v => v ?? double.NaN).ToList(),
                Code = r.Current?.WeatherCode,
            };
        }
        return outMap;
    }
}

public sealed class WeatherService
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(12) };
    private static readonly JsonSerializerOptions CacheJsonOpts = new() { NumberHandling = JsonNumberHandling.AllowNamedFloatingPointLiterals };
    private readonly string _cachePath;
    private int _seq;

    public Dictionary<string, DailyTemps> Temps { get; } = [];
    public DateTimeOffset? LastUpdated { get; private set; }
    public string? LastError { get; private set; }
    public bool IsLoading { get; private set; }

    public event Action? Updated;

    public static string DefaultCachePath()
    {
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return Path.Combine(appData, "WorldClock", "weather-cache.json");
    }

    public WeatherService(bool load = true, string? cachePath = null)
    {
        _cachePath = cachePath ?? DefaultCachePath();
        if (load && File.Exists(_cachePath))
        {
            try
            {
                var cached = JsonSerializer.Deserialize<Dictionary<string, DailyTemps>>(File.ReadAllText(_cachePath), CacheJsonOpts);
                if (cached != null)
                {
                    foreach (var kv in cached) Temps[kv.Key] = kv.Value;
                }
            }
            catch { }
        }
    }

    public async Task RefreshAsync(IReadOnlyList<City> cities)
    {
        var list = cities.ToList();
        if (list.Count == 0) return;
        int mySeq = Interlocked.Increment(ref _seq);
        IsLoading = true;
        Updated?.Invoke();

        try
        {
            var lat = string.Join(",", list.Select(c => c.Lat.ToString(CultureInfo.InvariantCulture)));
            var lon = string.Join(",", list.Select(c => c.Lon.ToString(CultureInfo.InvariantCulture)));
            var url = $"https://api.open-meteo.com/v1/forecast?latitude={lat}&longitude={lon}&daily=temperature_2m_max,temperature_2m_min&current=weather_code&timezone=auto&forecast_days=3";
            var json = await Http.GetStringAsync(url).ConfigureAwait(false);
            var decoded = WeatherCodec.Decode(json, list);
            if (mySeq != _seq) return;
            IsLoading = false;
            if (decoded != null)
            {
                foreach (var kv in decoded) Temps[kv.Key] = kv.Value;
                LastUpdated = DateTimeOffset.Now;
                LastError = null;
                SaveCache();
            }
            else
            {
                LastError = "Invalid weather response";
            }
        }
        catch (Exception ex)
        {
            if (mySeq != _seq) return;
            IsLoading = false;
            LastError = ex.Message;
        }
        Updated?.Invoke();
    }

    public void SaveCacheSync() => SaveCache();

    private void SaveCache()
    {
        try
        {
            var dir = Path.GetDirectoryName(_cachePath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            var tmp = Path.Combine(dir ?? ".", $".weather.tmp-{Guid.NewGuid():N}");
            File.WriteAllText(tmp, JsonSerializer.Serialize(Temps, CacheJsonOpts));
            File.Move(tmp, _cachePath, overwrite: true);
        }
        catch { }
    }
}

public sealed class CitySearcher
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(8) };
    private readonly IReadOnlyList<City> _catalog;
    private CancellationTokenSource? _cts;
    private int _seq;

    public List<City> Results { get; private set; }
    public bool IsSearching { get; private set; }
    public string? OfflineNote { get; private set; }
    public event Action? Updated;

    public CitySearcher(IReadOnlyList<City> catalog)
    {
        _catalog = catalog;
        Results = catalog.ToList();
    }

    private sealed class GeoResp
    {
        [JsonPropertyName("results")] public List<GeoItem>? Results { get; set; }
    }

    private sealed class GeoItem
    {
        [JsonPropertyName("id")] public int Id { get; set; }
        [JsonPropertyName("name")] public string Name { get; set; } = "";
        [JsonPropertyName("latitude")] public double Latitude { get; set; }
        [JsonPropertyName("longitude")] public double Longitude { get; set; }
        [JsonPropertyName("country")] public string? Country { get; set; }
        [JsonPropertyName("admin1")] public string? Admin1 { get; set; }
        [JsonPropertyName("timezone")] public string? Timezone { get; set; }
    }

    public async void Search(string rawQuery)
    {
        _cts?.Cancel();
        var q = (rawQuery ?? "").Trim();
        var local = DefaultCities.SearchLocal(q, _catalog);
        int mySeq = Interlocked.Increment(ref _seq);

        if (q.Length == 0)
        {
            Results = _catalog.ToList();
            IsSearching = false;
            OfflineNote = null;
            Updated?.Invoke();
            return;
        }

        Results = local;
        if (q.Length < 2)
        {
            IsSearching = false;
            OfflineNote = null;
            Updated?.Invoke();
            return;
        }

        IsSearching = true;
        OfflineNote = null;
        Updated?.Invoke();

        var cts = new CancellationTokenSource();
        _cts = cts;
        try
        {
            await Task.Delay(280, cts.Token);
            var url = $"https://geocoding-api.open-meteo.com/v1/search?name={Uri.EscapeDataString(q)}&count=12&language=en&format=json";
            var json = await Http.GetStringAsync(url, cts.Token);
            if (mySeq != _seq || cts.Token.IsCancellationRequested) return;

            var resp = JsonSerializer.Deserialize<GeoResp>(json);
            var merged = local.ToList();
            foreach (var item in resp?.Results ?? [])
            {
                if (string.IsNullOrWhiteSpace(item.Timezone)) continue;
                var country = string.Join(", ", new[] { item.Admin1, item.Country }.Where(s => !string.IsNullOrWhiteSpace(s)));
                var c = new City(
                    Id: $"geo-{item.Id}",
                    Name: item.Name,
                    Country: country,
                    TzId: item.Timezone,
                    Lat: Math.Round(item.Latitude, 2),
                    Lon: Math.Round(item.Longitude, 2)
                );
                bool exists = merged.Any(e =>
                    string.Equals(e.Name, c.Name, StringComparison.OrdinalIgnoreCase) &&
                    Math.Abs(e.Lat - c.Lat) < 0.25 &&
                    Math.Abs(e.Lon - c.Lon) < 0.25);
                if (!exists) merged.Add(c);
            }

            IsSearching = false;
            Results = merged;
            OfflineNote = null;
            Updated?.Invoke();
        }
        catch (OperationCanceledException) when (cts.Token.IsCancellationRequested) { }
        catch
        {
            if (mySeq != _seq) return;
            IsSearching = false;
            Results = local;
            OfflineNote = "Offline search: showing built-in cities";
            Updated?.Invoke();
        }
    }
}

public static class IntModExt
{
    public static int Mod(this int value, int n) => n <= 0 ? 0 : ((value % n) + n) % n;
}
