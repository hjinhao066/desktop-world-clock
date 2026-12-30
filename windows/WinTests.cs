using System;
using System.Globalization;
using System.IO;
using System.Linq;

namespace WorldClock;

public static class WinTests
{
    public static int RunAll(string? logPath = null)
    {
        int passed = 0;
        int failed = 0;
        var lines = new System.Collections.Generic.List<string>();

        void Check(bool cond, string name)
        {
            if (cond) passed++;
            else
            {
                failed++;
                var msg = $"FAIL: {name}";
                lines.Add(msg);
                Console.Error.WriteLine(msg);
            }
        }

        // 1. Sun/moon arc follows the local clock: noon highest, midnight lowest, horizon at 06:00/18:00, same in every city
        foreach (var tz in new[] { "America/New_York", "Europe/London", "Asia/Shanghai", "Asia/Kolkata", "Australia/Sydney" })
        {
            var c = new City(tz, tz, "", tz, 0, 0);
            foreach (var (month, day) in new[] { (6, 21), (12, 30) })
            {
                var y = Enumerable.Range(0, 24).Select(h =>
                {
                    var wall = new DateTime(2026, month, day, h, 0, 0);
                    return SkyMath.CurveY(SkyMath.Read(c, new DateTimeOffset(wall, c.TimeZone.GetUtcOffset(wall))).SkyHeight);
                }).ToArray();
                string at = $"{tz} {month}/{day}";
                Check(Math.Abs(y[12] - (GridMetrics.Horizon - GridMetrics.UpAmp)) < 0.01, $"{at} noon at top = {y[12]}");
                Check(Math.Abs(y[0] - (GridMetrics.Horizon + GridMetrics.DownAmp)) < 0.01, $"{at} midnight at bottom = {y[0]}");
                Check(Math.Abs(y[6] - GridMetrics.Horizon) < 0.01 && Math.Abs(y[18] - GridMetrics.Horizon) < 0.01, $"{at} horizon at 6 and 18");
                Check(Enumerable.Range(0, 12).All(h => y[h + 1] < y[h]), $"{at} rises every hour from midnight to noon");
                Check(Enumerable.Range(12, 11).All(h => y[h + 1] > y[h]), $"{at} sinks every hour from noon to midnight");
            }
        }

        // 2. Timezone + cross-midnight dayShift + 12h/24h
        var ny = new City("ny", "New York", "US", "America/New_York", 40.71, -74.01);
        var bj = new City("bj", "Beijing", "China", "Asia/Shanghai", 39.90, 116.40);
        var tCross = DateTimeOffset.Parse("2026-12-14T16:30:00Z", CultureInfo.InvariantCulture);
        var nyTz = TimeZoneHelper.Resolve("America/New_York");
        var bjTz = TimeZoneHelper.Resolve("Asia/Shanghai");

        var rNY = SkyMath.Read(ny, tCross, nyTz, use12Hour: false);
        var rBJ = SkyMath.Read(bj, tCross, nyTz, use12Hour: false);
        Check(rNY.Time == "11:30" && rNY.Date == "12/14" && rNY.DayShift == 0, $"NY 24h reading = {rNY}");
        Check(rBJ.Time == "00:30" && rBJ.Date == "12/15" && rBJ.DayShift == 1, $"BJ cross-midnight = {rBJ}");

        var rBJ12 = SkyMath.Read(bj, tCross, nyTz, use12Hour: true);
        Check(rBJ12.Time == "12:30" && rBJ12.AmPm == "AM", $"BJ 12h midnight = {rBJ12}");

        var tNoon = DateTimeOffset.Parse("2026-12-14T17:05:00Z", CultureInfo.InvariantCulture);
        var rNYNoon = SkyMath.Read(ny, tNoon, nyTz, use12Hour: true);
        Check(rNYNoon.Time == "12:05" && rNYNoon.AmPm == "PM", $"NY 12h noon = {rNYNoon}");

        var rNYFromBJ = SkyMath.Read(ny, tCross, bjTz, use12Hour: false);
        Check(rNYFromBJ.DayShift == -1 && rNYFromBJ.DayLabel == "Yesterday", $"NY from BJ dayShift = {rNYFromBJ.DayShift}");

        // DST midnight spring-forward parity check (America/Santiago 2026-09-06)
        var dstDate = DateTimeOffset.Parse("2026-09-06T16:00:00Z", CultureInfo.InvariantCulture);
        var sclTz = TimeZoneHelper.Resolve("America/Santiago");
        var tyo = new City("tyo", "Tokyo", "Japan", "Asia/Tokyo", 35.68, 139.69);
        var rTyoFromScl = SkyMath.Read(tyo, dstDate, sclTz, use12Hour: false);
        Check(rTyoFromScl.DayShift == 1, $"Santiago DST midnight dayShift to Tokyo = {rTyoFromScl.DayShift}");

        // NaN weather cache save + reload round-trip
        var nanCache = Path.Combine(Path.GetTempPath(), $"wc-win-nan-{Guid.NewGuid():N}.json");
        try
        {
            var ws = new WeatherService(load: false, cachePath: nanCache);
            ws.Temps["ny"] = new DailyTemps { Dates = ["2026-12-14"], MaxC = [double.NaN], MinC = [2.0], Code = 0 };
            ws.SaveCacheSync();
            var ws2 = new WeatherService(load: true, cachePath: nanCache);
            Check(ws2.Temps.TryGetValue("ny", out var loadedNan) && double.IsNaN(loadedNan.MaxC[0]), "NaN weather cache round-trip");
        }
        finally
        {
            try { if (File.Exists(nanCache)) File.Delete(nanCache); } catch { }
        }

        // 3. Weather decoding
        string singleJson = """{"daily":{"time":["2026-12-14"],"temperature_2m_max":[12.3],"temperature_2m_min":[2.1]},"current":{"weather_code":3}}""";
        var decSingle = WeatherCodec.Decode(singleJson, [ny]);
        Check(decSingle != null && decSingle["ny"].MaxC[0] == 12.3 && decSingle["ny"].Code == 3, "Single-city weather decode");

        Check(WeatherCodec.Decode(singleJson, [ny, bj]) == null, "Mismatched city count returns null");

        string nullTemp = """{"daily":{"time":["2026-12-14"],"temperature_2m_max":[null],"temperature_2m_min":[2.0]},"current":{"weather_code":0}}""";
        var decNull = WeatherCodec.Decode(nullTemp, [ny]);
        Check(decNull != null && decNull["ny"].Today(ny.TimeZone, tCross) is null, "NaN temperature returns null");

        Check(WeatherCodec.Decode("{broken", [ny]) == null, "Malformed weather JSON returns null");

        // 4. TempScale & Phase
        Check(TempScale.Pos(-30) == 0.0 && TempScale.Pos(50) == 1.0, "TempScale clamping");
        Check(TempScale.LowHigh(null) == "– / –", "Null temp formatting");
        Check(TempScale.LowHigh((-2.4, 8.6)) == "-2° / 9°", "Celsius rounding");
        Check(TempScale.LowHigh((0, 10), TempScale.Fahrenheit) == "32° / 50°", "Fahrenheit conversion");
        foreach (var (h, m, want, night) in new[]
        {
            (0, 0, SkyPhase.Night, true), (5, 59, SkyPhase.Night, true), (6, 0, SkyPhase.Sunrise, false), (6, 59, SkyPhase.Sunrise, false),
            (7, 0, SkyPhase.Day, false), (12, 0, SkyPhase.Day, false), (16, 59, SkyPhase.Day, false), (17, 0, SkyPhase.Sunset, false),
            (17, 59, SkyPhase.Sunset, false), (18, 0, SkyPhase.Moonrise, true), (18, 59, SkyPhase.Moonrise, true), (19, 0, SkyPhase.Night, true),
            (23, 59, SkyPhase.Night, true),
        })
        {
            var r = new Reading("", null, "", 0, h + m / 60.0);
            Check(SkyMath.Phase(r) == want && r.IsNight == night, $"Phase at {h}:{m:D2} = {SkyMath.Phase(r)}");
        }

        // Horizon animation: 4 s of frames, then one wait until the next 8 s cycle
        var cycle = DateTimeOffset.FromUnixTimeSeconds(8 * 200_000_000L);
        Check(TwilightCycle.Progress(cycle) == 0 && TwilightCycle.Progress(cycle.AddSeconds(2)) == 0.5 && TwilightCycle.Progress(cycle.AddSeconds(6)) == 1, "Animation progress");
        int frames = 0;
        for (var at = cycle; at < cycle.AddSeconds(16) && frames < 1000; at += TwilightCycle.NextDelay(at)) frames++;
        Check(frames is >= 266 and <= 272, $"Two cycles = two 4 s bursts, got {frames} frames");

        // 5. CityStore persistence, deduplication, last-city guard, corrupt recovery
        var tmpDir = Path.Combine(Path.GetTempPath(), $"wc-win-test-{Guid.NewGuid():N}");
        Directory.CreateDirectory(tmpDir);
        var storeFile = Path.Combine(tmpDir, "settings.json");
        try
        {
            File.WriteAllText(storeFile, "{corrupt json");
            var store = new CityStore(storeFile);
            Check(store.Settings.Cities.Count == 5, "Corrupt settings falls back to 5 defaults");
            Check(File.Exists(storeFile + ".bad"), "Corrupt settings backed up to .bad");

            var tokyo = new City("tyo", "Tokyo", "Japan", "Asia/Tokyo", 35.68, 139.69);
            store.AddCity(tokyo);
            store.AddCity(tokyo);
            Check(store.Settings.Cities.Count == 6, "Add city + prevent duplicate");
            store.ShiftOffset(-1); // moves offset to 5
            store.SaveSync();

            var reloaded = new CityStore(storeFile);
            Check(reloaded.Settings.Cities.Count == 6 && reloaded.Settings.Offset == 5, "Reload persisted cities & offset");

            foreach (var c in reloaded.Settings.Cities.Skip(1).ToList())
            {
                reloaded.RemoveCity(c.Id);
            }
            Check(reloaded.Settings.Cities.Count == 1 && reloaded.Settings.Offset == 0, "Shrunk to 1 city and clamped offset");
            reloaded.RemoveCity(reloaded.Settings.Cities[0].Id);
            Check(reloaded.Settings.Cities.Count == 1, "Refuses removing last city");

            // 6. Catalog & timezone resolution for ALL 121 cities
            var catalog = DefaultCities.LoadCatalog();
            Check(catalog.Count >= 100, $"Loaded catalog count = {catalog.Count}");
            bool allTzValid = catalog.All(c => c.TimeZone != null);
            Check(allTzValid, "All catalog IANA timezones resolved on Windows");
            Check(DefaultCities.SearchLocal("   ", catalog).Count == catalog.Count, "Whitespace query returns full catalog");
            Check(DefaultCities.SearchLocal("西雅图", catalog).Any(c => c.Id == "sea"), "Chinese alias search finds Seattle");
            Check(DefaultCities.SearchLocal("zzzz-nonexistent-123", catalog).Count == 0, "Nonexistent query returns empty");
        }
        finally
        {
            try { Directory.Delete(tmpDir, true); } catch { }
        }

        var summary = $"Windows self-tests: {passed} passed, {failed} failed";
        lines.Add(summary);
        Console.WriteLine(summary);
        if (!string.IsNullOrEmpty(logPath))
        {
            File.WriteAllLines(logPath, lines);
        }
        return failed;
    }
}
