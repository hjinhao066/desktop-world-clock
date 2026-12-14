import Foundation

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

    // 1. Solar elevation sanity (solar noon at equator on vernal equinox ~2026-03-20T12:07Z at lon 0 should be > 85°)
    let iso = ISO8601DateFormatter()
    let eqNoon = iso.date(from: "2026-03-20T12:07:00Z")!
    let eqElev = solarElevation(lat: 0, lon: 0, at: eqNoon)
    check(eqElev > 85 && eqElev <= 90, "Solar elevation equinox noon at (0,0) = \(eqElev)")

    let nyMidnight = iso.date(from: "2026-12-14T05:00:00Z")! // 00:00 EST in NY
    let nyElev = solarElevation(lat: 40.71, lon: -74.01, at: nyMidnight)
    check(nyElev < -50, "Solar elevation NY midnight = \(nyElev)")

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
    check(phase(Reading(time: "12:00", ampm: nil, date: "12/14", dayShift: 0, hour: 12, elevation: 25)) == .day, "Phase day")
    check(phase(Reading(time: "07:00", ampm: nil, date: "12/14", dayShift: 0, hour: 7, elevation: 1)) == .sunrise, "Phase sunrise")
    check(phase(Reading(time: "17:00", ampm: nil, date: "12/14", dayShift: 0, hour: 17, elevation: -2)) == .sunset, "Phase sunset")
    check(phase(Reading(time: "23:00", ampm: nil, date: "12/14", dayShift: 0, hour: 23, elevation: -20)) == .night, "Phase night")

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
