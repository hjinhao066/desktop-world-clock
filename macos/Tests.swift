import Foundation
import SwiftUI

func runMacSelfTests() -> Int {
    var passed = 0
    var failed = 0

    func check(_ cond: Bool, _ name: String) {
        if cond {
            passed += 1
        } else {
            failed += 1
            fputs("FAIL: \(name)\n", stderr)
        }
    }

    // 1. Sun/moon arc follows the local clock: noon highest, midnight lowest, horizon at 06:00/18:00, same in every city
    let iso = ISO8601DateFormatter()
    let arcCities: [(String, Double, Double)] = [("America/New_York", 40.71, -74.01), ("Europe/London", 51.51, -0.13),
                                                 ("Asia/Shanghai", 39.90, 116.40), ("Asia/Kolkata", 28.61, 77.21), ("Australia/Sydney", -33.87, 151.21)]
    for (tz, lat, lon) in arcCities {
        let c = City(id: tz, name: tz, country: "", tzId: tz, lat: lat, lon: lon)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = c.tz
        for (month, day) in [(6, 21), (12, 30)] {
            let y = (0..<24).map { h in
                curveY(read(c, at: cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: h))!).height)
            }
            check(abs(y[12] - (Grid.horizon - Grid.upAmp)) < 0.01, "\(tz) \(month)/\(day) noon at top = \(y[12])")
            check(abs(y[0] - (Grid.horizon + Grid.downAmp)) < 0.01, "\(tz) \(month)/\(day) midnight at bottom = \(y[0])")
            check(abs(y[6] - Grid.horizon) < 0.01 && abs(y[18] - Grid.horizon) < 0.01, "\(tz) \(month)/\(day) horizon at 6 and 18")
            check((0..<12).allSatisfy { y[$0 + 1] < y[$0] }, "\(tz) \(month)/\(day) rises every hour from midnight to noon")
            check((12..<23).allSatisfy { y[$0 + 1] > y[$0] }, "\(tz) \(month)/\(day) sinks every hour from noon to midnight")
        }
    }

    // 2. Timezone & cross-midnight dayShift + 12h/24h formatting
    let ny = City(id: "ny", name: "New York", country: "US", tzId: "America/New_York", lat: 40.71, lon: -74.01)
    let bj = City(id: "bj", name: "Beijing", country: "China", tzId: "Asia/Shanghai", lat: 39.90, lon: 116.40)
    let tCross = iso.date(from: "2026-12-14T16:30:00Z")! // NY 11:30 AM 12/14, BJ 00:30 AM 12/15
    let rNY = read(ny, at: tCross, localTZ: TimeZone(identifier: "America/New_York")!, use12Hour: false)
    let rBJ = read(bj, at: tCross, localTZ: TimeZone(identifier: "America/New_York")!, use12Hour: false)
    check(rNY.time == "11:30" && rNY.date == "12/14" && rNY.dayShift == 0, "NY 24h reading = \(rNY)")
    check(rBJ.time == "00:30" && rBJ.date == "12/15" && rBJ.dayShift == 1, "BJ cross-midnight dayShift = \(rBJ)")

    let rBJ12 = read(bj, at: tCross, localTZ: TimeZone(identifier: "America/New_York")!, use12Hour: true)
    check(rBJ12.time == "12:30" && rBJ12.ampm == "AM", "BJ 12h midnight = \(rBJ12)")

    let rNY12Noon = read(ny, at: iso.date(from: "2026-12-14T17:05:00Z")!, localTZ: TimeZone(identifier: "America/New_York")!, use12Hour: true)
    check(rNY12Noon.time == "12:05" && rNY12Noon.ampm == "PM", "NY 12h noon = \(rNY12Noon)")

    // Reverse dayShift (-1)
    let rNYFromBJ = read(ny, at: tCross, localTZ: TimeZone(identifier: "Asia/Shanghai")!, use12Hour: false)
    check(rNYFromBJ.dayShift == -1 && rNYFromBJ.dayLabel == "Yesterday", "NY relative to BJ = \(rNYFromBJ.dayShift)")

    // Bug #7: DST spring-forward at midnight (America/Santiago 2026-09-06)
    let dstDate = iso.date(from: "2026-09-06T16:00:00Z")!
    let santiagoTZ = TimeZone(identifier: "America/Santiago")!
    let tyo = City(id: "tyo", name: "Tokyo", country: "Japan", tzId: "Asia/Tokyo", lat: 35.68, lon: 139.69)
    let rTyoFromScl = read(tyo, at: dstDate, localTZ: santiagoTZ, use12Hour: false)
    check(rTyoFromScl.dayShift == 1, "Santiago DST midnight dayShift to Tokyo = \(rTyoFromScl.dayShift)")

    // Bug #1: Weather cache save & reload when DailyTemps contains .nan
    let nanCacheFile = FileManager.default.temporaryDirectory.appendingPathComponent("wc-nan-cache-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: nanCacheFile) }
    let wCache = Weather(load: false, cacheURL: nanCacheFile)
    wCache.temps["ny"] = DailyTemps(dates: ["2026-12-14"], maxC: [.nan], minC: [2.0], code: 0)
    let cacheSaved = wCache.saveCacheSync()
    let wReloaded = Weather(load: true, cacheURL: nanCacheFile)
    check(cacheSaved && wReloaded.temps["ny"] != nil && wReloaded.temps["ny"]!.maxC[0].isNaN, "NaN weather cache round-trip")

    // Bug #8: Geocoding URL encoding preserves '+' and '&'
    let geoURL = CitySearcher.buildSearchURL(query: "c+d&count=1")?.absoluteString ?? ""
    check(geoURL.contains("name=c%2Bd%26count%3D1"), "Geocoding query encodes + and &: \(geoURL)")

    // 3. Weather decoding: single city object vs multi city array vs malformed vs mismatch
    let singleJSON = #"{"daily":{"time":["2026-12-14"],"temperature_2m_max":[12.3],"temperature_2m_min":[2.1]},"current":{"weather_code":3}}"#.data(using: .utf8)!
    let decSingle = decodeWeatherResponse(data: singleJSON, cities: [ny])
    check(decSingle?["ny"]?.maxC == [12.3] && decSingle?["ny"]?.code == 3, "Single-city object decode")

    let mismatch = decodeWeatherResponse(data: singleJSON, cities: [ny, bj])
    check(mismatch == nil, "Mismatched city count returns nil")

    let nullTempJSON = #"{"daily":{"time":["2026-12-14"],"temperature_2m_max":[null],"temperature_2m_min":[2.0]},"current":{"weather_code":0}}"#.data(using: .utf8)!
    let decNull = decodeWeatherResponse(data: nullTempJSON, cities: [ny])
    check(decNull?["ny"]?.today(in: ny.tz, at: tCross) == nil, "NaN temperature safely returns nil")

    let badJSON = #"{broken"#.data(using: .utf8)!
    check(decodeWeatherResponse(data: badJSON, cities: [ny]) == nil, "Malformed weather JSON returns nil")

    // 4. TempScale & Phase & CurveY
    check(TempScale.pos(-30) == 0.0 && TempScale.pos(50) == 1.0, "TempScale clamping")
    check(lowHigh(nil) == "– / –", "Nil temp formatting")
    check(lowHigh((-2.4, 8.6)) == "-2° / 9°", "Celsius rounding")
    check(lowHigh((0, 10), fahrenheit) == "32° / 50°", "Fahrenheit conversion")
    func at(_ h: Int, _ m: Int) -> Reading {
        Reading(time: "", ampm: nil, date: "", dayShift: 0, hour: Double(h) + Double(m) / 60)
    }
    let phases: [(Int, Int, Phase, Bool)] = [
        (0, 0, .night, true), (5, 59, .night, true), (6, 0, .sunrise, false), (6, 59, .sunrise, false),
        (7, 0, .day, false), (12, 0, .day, false), (16, 59, .day, false), (17, 0, .sunset, false), (17, 59, .sunset, false),
        (18, 0, .moonrise, true), (18, 59, .moonrise, true), (19, 0, .night, true), (23, 59, .night, true),
    ]
    for (h, m, want, night) in phases {
        check(phase(at(h, m)) == want && at(h, m).isNight == night, "Phase at \(h):\(m) = \(phase(at(h, m)))")
    }

    // Horizon animation: 4s of frames, then holds until the next 8s cycle; dates always advance
    let base = Date(timeIntervalSinceReferenceDate: 8 * 100_000_000)
    let ticks = Array(TwilightCycle().entries(from: base, mode: .normal).prefix { $0 < base.addingTimeInterval(16) })
    check(zip(ticks, ticks.dropFirst()).allSatisfy { $0 < $1 }, "Animation ticks strictly advance")
    check((240...246).contains(ticks.count), "Two cycles = two 4s bursts, got \(ticks.count) frames")
    check(TwilightCycle.progress(at: base) == 0 && TwilightCycle.progress(at: base.addingTimeInterval(2)) == 0.5
          && TwilightCycle.progress(at: base.addingTimeInterval(6)) == 1, "Animation progress")

    // 5. CityStore persistence, deduplication, last-city guard, corrupt recovery
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("wc-test-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    let storeFile = tmpDir.appendingPathComponent("settings.json")
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    // Write corrupt settings first
    try? "{corrupt json".data(using: .utf8)?.write(to: storeFile)
    let store = CityStore(fileURL: storeFile, migrateDefaults: false)
    check(store.settings.cities.count == 5, "Corrupt settings falls back to 5 defaults")
    check(FileManager.default.fileExists(atPath: storeFile.appendingPathExtension("bad").path), "Corrupt settings backed up to .bad")

    let tokyo = City(id: "tyo", name: "Tokyo", country: "Japan", tzId: "Asia/Tokyo", lat: 35.68, lon: 139.69)
    store.addCity(tokyo)
    store.addCity(tokyo) // duplicate
    check(store.settings.cities.count == 6, "Add city + prevent duplicate = \(store.settings.cities.count)")
    store.settings.offset = 5
    store.saveSync()

    let reloaded = CityStore(fileURL: storeFile, migrateDefaults: false)
    check(reloaded.settings.cities.count == 6 && reloaded.settings.offset == 5, "Reloaded persisted cities & offset")

    // Remove down to 1 city; removing last must be blocked; offset clamps to 0
    for c in reloaded.settings.cities.dropFirst() {
        reloaded.removeCity(id: c.id)
    }
    check(reloaded.settings.cities.count == 1 && reloaded.settings.offset == 0, "Shrunk to 1 city and clamped offset")
    let lastId = reloaded.settings.cities[0].id
    reloaded.removeCity(id: lastId)
    check(reloaded.settings.cities.count == 1, "Refuses removing last remaining city")

    // 6. Catalog search boundary inputs
    let catalog = DefaultCities.loadCatalog()
    check(catalog.count >= 100, "Loaded catalog count = \(catalog.count)")
    check(DefaultCities.searchLocal("   ", in: catalog).count == catalog.count, "Whitespace query returns full catalog")
    check(DefaultCities.searchLocal("西雅图", in: catalog).contains(where: { $0.id == "sea" }), "Chinese alias search finds Seattle")
    check(DefaultCities.searchLocal("zzzz-nonexistent-123", in: catalog).isEmpty, "Nonexistent query returns empty")

    print("Mac self-tests: \(passed) passed, \(failed) failed")
    return failed
}
