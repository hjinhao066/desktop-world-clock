import Foundation
import SwiftUI

// MARK: - City & Catalog Models

struct City: Codable, Identifiable, Equatable, Hashable {
    let id: String
    let name: String
    let country: String
    let tzId: String
    let lat: Double
    let lon: Double
    var aliases: [String]?

    enum CodingKeys: String, CodingKey {
        case id, name, country, tzId = "tz", lat, lon, aliases
    }

    var tz: TimeZone {
        TimeZone(identifier: tzId) ?? .gmt
    }
}

struct AppSettings: Codable, Equatable {
    var version: Int = 1
    var cities: [City]
    var offset: Int = 0
    var use12Hour: Bool = false
    var pinToDesktop: Bool = true
    var originX: Double?
    var originY: Double?
}

enum DefaultCities {
    static let list: [City] = [
        City(id: "ny", name: "New York", country: "United States", tzId: "America/New_York", lat: 40.71, lon: -74.01, aliases: ["NYC", "纽约"]),
        City(id: "ldn", name: "London", country: "United Kingdom", tzId: "Europe/London", lat: 51.51, lon: -0.13, aliases: ["UK", "伦敦"]),
        City(id: "dxb", name: "Dubai", country: "UAE", tzId: "Asia/Dubai", lat: 25.20, lon: 55.27, aliases: ["迪拜"]),
        City(id: "bj", name: "Beijing", country: "China", tzId: "Asia/Shanghai", lat: 39.90, lon: 116.40, aliases: ["北京"]),
        City(id: "syd", name: "Sydney", country: "Australia", tzId: "Australia/Sydney", lat: -33.87, lon: 151.21, aliases: ["悉尼"]),
    ]

    static func loadCatalog() -> [City] {
        let candidates: [URL?] = [
            Bundle.main.url(forResource: "cities-catalog", withExtension: "json"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("shared/cities-catalog.json"),
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("shared/cities-catalog.json"),
        ]
        for urlOpt in candidates {
            guard let url = urlOpt, let data = try? Data(contentsOf: url),
                  let decoded = try? JSONDecoder().decode([City].self, from: data), !decoded.isEmpty else {
                continue
            }
            return decoded
        }
        return list
    }

    static func searchLocal(_ query: String, in catalog: [City]) -> [City] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return catalog }
        return catalog.filter { city in
            if city.name.lowercased().contains(q) { return true }
            if city.country.lowercased().contains(q) { return true }
            if city.tzId.lowercased().contains(q) { return true }
            if let aliases = city.aliases, aliases.contains(where: { $0.lowercased().contains(q) }) {
                return true
            }
            return false
        }
    }
}

// MARK: - Persistent Store (Atomic Write + Corrupt Backup)

final class CityStore: ObservableObject {
    @Published var settings: AppSettings
    let catalog: [City]
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.jinhao.worldclock.store")

    static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("WorldClock/settings.json", isDirectory: false)
    }

    init(fileURL: URL = CityStore.defaultStorageURL(), catalog: [City] = DefaultCities.loadCatalog(), migrateDefaults: Bool = true) {
        self.fileURL = fileURL
        self.catalog = catalog
        self.settings = CityStore.loadOrMigrate(from: fileURL, migrateDefaults: migrateDefaults)
    }

    private static func loadOrMigrate(from url: URL, migrateDefaults: Bool) -> AppSettings {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            if let data = try? Data(contentsOf: url),
               var decoded = try? JSONDecoder().decode(AppSettings.self, from: data),
               !decoded.cities.isEmpty {
                decoded.offset = normalizeOffset(decoded.offset, count: decoded.cities.count)
                return decoded
            } else {
                // Backup corrupt file before falling back to defaults
                let badURL = url.appendingPathExtension("bad")
                try? fm.removeItem(at: badURL)
                try? fm.moveItem(at: url, to: badURL)
            }
        }

        var originX: Double?
        var originY: Double?
        var offset = 0
        if migrateDefaults {
            if let s = UserDefaults.standard.string(forKey: "WorldClockOrigin") {
                let p = NSPointFromString(s)
                originX = Double(p.x)
                originY = Double(p.y)
            }
            offset = UserDefaults.standard.integer(forKey: "WorldClockOffset")
        }
        return AppSettings(
            version: 1,
            cities: DefaultCities.list,
            offset: normalizeOffset(offset, count: DefaultCities.list.count),
            use12Hour: false,
            pinToDesktop: true,
            originX: originX,
            originY: originY
        )
    }

    static func normalizeOffset(_ offset: Int, count: Int) -> Int {
        guard count > Carousel.visible else { return 0 }
        return ((offset % count) + count) % count
    }

    func save() {
        let snapshot = settings
        let target = fileURL
        queue.async {
            Self.writeAtomically(snapshot, to: target)
        }
    }

    func saveSync() {
        let snapshot = settings
        let target = fileURL
        queue.sync {
            Self.writeAtomically(snapshot, to: target)
        }
    }

    private static func writeAtomically(_ settings: AppSettings, to url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(settings) else { return }
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        do {
            try data.write(to: tmp, options: .atomic)
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: url)
            }
        } catch {
            try? fm.removeItem(at: tmp)
        }
    }

    func addCity(_ city: City) {
        if settings.cities.contains(where: { isDuplicate($0, city) }) { return }
        settings.cities.append(city)
        settings.offset = Self.normalizeOffset(settings.offset, count: settings.cities.count)
        save()
    }

    func removeCity(id: String) {
        guard settings.cities.count > 1 else { return }
        settings.cities.removeAll { $0.id == id }
        settings.offset = Self.normalizeOffset(settings.offset, count: settings.cities.count)
        save()
    }

    func moveCities(fromOffsets: IndexSet, toOffset: Int) {
        settings.cities.move(fromOffsets: fromOffsets, toOffset: toOffset)
        save()
    }

    func moveCity(id: String, delta: Int) {
        guard let idx = settings.cities.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + delta
        guard target >= 0 && target < settings.cities.count else { return }
        settings.cities.swapAt(idx, target)
        save()
    }

    func resetToDefaultCities() {
        settings.cities = DefaultCities.list
        settings.offset = 0
        save()
    }

    func isDuplicate(_ a: City, _ b: City) -> Bool {
        if a.id == b.id { return true }
        return a.name.caseInsensitiveCompare(b.name) == .orderedSame
            && abs(a.lat - b.lat) < 0.05
            && abs(a.lon - b.lon) < 0.05
    }
}

// MARK: - Solar Elevation (NOAA simplified formula, < 1° error)

func solarElevation(lat: Double, lon: Double, at date: Date) -> Double {
    let rad = Double.pi / 180
    let d = date.timeIntervalSince1970 / 86400 + 2440587.5 - 2451545.0
    let g = (357.529 + 0.98560028 * d) * rad
    let q = 280.459 + 0.98564736 * d
    let L = (q + 1.915 * sin(g) + 0.020 * sin(2 * g)) * rad
    let e = (23.439 - 0.00000036 * d) * rad
    let ra = atan2(cos(e) * sin(L), cos(L)) / rad
    let dec = asin(sin(e) * sin(L))
    let gmst = (18.697374558 + 24.06570982441908 * d).truncatingRemainder(dividingBy: 24)
    let ha = ((gmst * 15 + lon - ra).truncatingRemainder(dividingBy: 360)) * rad
    let sinAlt = min(1.0, max(-1.0, sin(lat * rad) * sin(dec) + cos(lat * rad) * cos(dec) * cos(ha)))
    let alt = asin(sinAlt)
    return alt / rad
}

// MARK: - Time & Reading

struct Reading: Equatable {
    let time: String
    let ampm: String?        // nil in 24h mode, "AM"/"PM" in 12h mode
    let date: String         // M/d
    let dayShift: Int        // +1 Tomorrow, -1 Yesterday, 0 Today
    let hour: Double         // local 24h hour (with minutes)
    let elevation: Double    // degrees

    var dayLabel: String {
        switch dayShift {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        default: return dayShift > 0 ? "+\(dayShift) days" : "\(dayShift) days"
        }
    }
}

func read(_ city: City, at date: Date, localTZ: TimeZone = .current, use12Hour: Bool = false) -> Reading {
    var there = Calendar(identifier: .gregorian)
    there.timeZone = city.tz
    let c = there.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    let h = c.hour ?? 0
    let m = c.minute ?? 0

    var local = Calendar(identifier: .gregorian)
    local.timeZone = localTZ
    let l = local.dateComponents([.year, .month, .day], from: date)
    var utcCal = Calendar(identifier: .gregorian)
    utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
    var diff = 0
    if let a = utcCal.date(from: DateComponents(year: l.year, month: l.month, day: l.day, hour: 12)),
       let b = utcCal.date(from: DateComponents(year: c.year, month: c.month, day: c.day, hour: 12)) {
        diff = utcCal.dateComponents([.day], from: a, to: b).day ?? 0
    }

    let timeStr: String
    let ampm: String?
    if use12Hour {
        let h12 = h % 12 == 0 ? 12 : h % 12
        timeStr = String(format: "%d:%02d", h12, m)
        ampm = h < 12 ? "AM" : "PM"
    } else {
        timeStr = String(format: "%02d:%02d", h, m)
        ampm = nil
    }

    return Reading(
        time: timeStr,
        ampm: ampm,
        date: "\(c.month ?? 0)/\(c.day ?? 0)",
        dayShift: diff,
        hour: Double(h) + Double(m) / 60.0,
        elevation: solarElevation(lat: city.lat, lon: city.lon, at: date)
    )
}

// MARK: - Weather (Open-Meteo, Keyless)

struct DailyTemps: Codable, Equatable {
    let dates: [String]      // yyyy-MM-dd
    let maxC: [Double]
    let minC: [Double]
    var code: Int?

    func today(in tz: TimeZone, at date: Date) -> (low: Double, high: Double)? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "yyyy-MM-dd"
        guard let i = dates.firstIndex(of: f.string(from: date)),
              i < maxC.count, i < minC.count,
              !maxC[i].isNaN, !minC[i].isNaN else { return nil }
        return (minC[i], maxC[i])
    }
}

struct OpenMeteoForecastResp: Decodable {
    struct Daily: Decodable {
        let time: [String]
        let temperature_2m_max: [Double?]
        let temperature_2m_min: [Double?]
    }
    struct Current: Decodable {
        let weather_code: Int?
    }
    let daily: Daily
    let current: Current?
}

func decodeWeatherResponse(data: Data, cities: [City]) -> [String: DailyTemps]? {
    let resp: [OpenMeteoForecastResp]
    if let many = try? JSONDecoder().decode([OpenMeteoForecastResp].self, from: data) {
        resp = many
    } else if let one = try? JSONDecoder().decode(OpenMeteoForecastResp.self, from: data) {
        resp = [one]
    } else {
        return nil
    }
    guard resp.count == cities.count else { return nil }
    var out: [String: DailyTemps] = [:]
    for (c, r) in zip(cities, resp) {
        out[c.id] = DailyTemps(
            dates: r.daily.time,
            maxC: r.daily.temperature_2m_max.map { $0 ?? .nan },
            minC: r.daily.temperature_2m_min.map { $0 ?? .nan },
            code: r.current?.weather_code
        )
    }
    return out
}

final class Weather: ObservableObject {
    @Published var temps: [String: DailyTemps]
    @Published var lastUpdated: Date?
    @Published var lastError: String?
    @Published var isLoading: Bool = false

    private let cacheURL: URL
    private let cacheQueue = DispatchQueue(label: "com.jinhao.worldclock.weathercache")
    private var timer: Timer?
    private var requestSeq: Int = 0
    private var currentCities: [City] = DefaultCities.list

    private static func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "Inf", negativeInfinity: "-Inf", nan: "NaN")
        return dec
    }

    private static func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "Inf", negativeInfinity: "-Inf", nan: "NaN")
        return enc
    }

    static func defaultCacheURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("WorldClock/weather-cache.json", isDirectory: false)
    }

    init(load: Bool = true, cacheURL: URL = Weather.defaultCacheURL()) {
        self.cacheURL = cacheURL
        let dec = Self.makeDecoder()
        if load {
            if let d = try? Data(contentsOf: cacheURL),
               let t = try? dec.decode([String: DailyTemps].self, from: d) {
                temps = t
            } else if let d = UserDefaults.standard.data(forKey: "WorldClockTemps"),
                      let t = try? dec.decode([String: DailyTemps].self, from: d) {
                temps = t
            } else {
                temps = [:]
            }
        } else {
            temps = [:]
        }
    }

    func start(cities: [City]) {
        currentCities = cities
        refresh(cities: cities)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.refresh(cities: self.currentCities)
        }
    }

    func updateCities(_ cities: [City]) {
        currentCities = cities
        refresh(cities: cities)
    }

    func refresh(cities: [City]) {
        currentCities = cities
        guard !cities.isEmpty else { return }
        requestSeq += 1
        let seq = requestSeq
        let list = cities
        let lat = list.map { String($0.lat) }.joined(separator: ",")
        let lon = list.map { String($0.lon) }.joined(separator: ",")
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&daily=temperature_2m_max,temperature_2m_min&current=weather_code&timezone=auto&forecast_days=3") else { return }

        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        DispatchQueue.main.async {
            if seq == self.requestSeq { self.isLoading = true }
        }

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            let httpOK = (response as? HTTPURLResponse).map { (200...299).contains($0.statusCode) } ?? false
            let decoded = (httpOK && data != nil) ? decodeWeatherResponse(data: data!, cities: list) : nil

            DispatchQueue.main.async {
                guard seq == self.requestSeq else { return }
                self.isLoading = false
                if let decoded {
                    // Merge so cached entries for other cities stay intact if needed, and new cities update immediately
                    for (k, v) in decoded {
                        self.temps[k] = v
                    }
                    self.lastUpdated = Date()
                    self.lastError = nil
                    self.saveCache()
                } else {
                    self.lastError = error?.localizedDescription ?? "Weather unavailable"
                }
            }
        }.resume()
    }

    private func saveCache() {
        let snapshot = temps
        let target = cacheURL
        cacheQueue.async {
            _ = Self.writeCacheAtomically(snapshot, to: target)
        }
    }

    @discardableResult
    func saveCacheSync() -> Bool {
        let snapshot = temps
        let target = cacheURL
        return cacheQueue.sync {
            Self.writeCacheAtomically(snapshot, to: target)
        }
    }

    private static func writeCacheAtomically(_ snapshot: [String: DailyTemps], to target: URL) -> Bool {
        let dir = target.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let d = try? makeEncoder().encode(snapshot) else { return false }
        do {
            try d.write(to: target, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

// MARK: - Geocoding Search (Open-Meteo, Keyless)

struct GeocodingResp: Decodable {
    struct Item: Decodable {
        let id: Int
        let name: String
        let latitude: Double
        let longitude: Double
        let country: String?
        let admin1: String?
        let timezone: String?
    }
    let results: [Item]?
}

final class CitySearcher: ObservableObject {
    @Published var results: [City] = []
    @Published var isSearching: Bool = false
    @Published var onlineOfflineNote: String?

    private let catalog: [City]
    private var seq: Int = 0
    private var debounceWork: DispatchWorkItem?

    init(catalog: [City]) {
        self.catalog = catalog
        self.results = catalog
    }

    func search(_ rawQuery: String) {
        debounceWork?.cancel()
        let q = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let localMatches = DefaultCities.searchLocal(q, in: catalog)
        seq += 1
        let currentSeq = seq

        if q.isEmpty {
            results = catalog
            isSearching = false
            onlineOfflineNote = nil
            return
        }

        results = localMatches
        guard q.count >= 2 else {
            isSearching = false
            onlineOfflineNote = nil
            return
        }

        isSearching = true
        onlineOfflineNote = nil

        let work = DispatchWorkItem { [weak self] in
            self?.fetchRemote(query: q, localMatches: localMatches, seq: currentSeq)
        }
        debounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
    }

    static func buildSearchURL(query: String) -> URL? {
        var comps = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        comps?.queryItems = [
            URLQueryItem(name: "name", value: query),
            URLQueryItem(name: "count", value: "12"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json"),
        ]
        if let encodedQuery = comps?.percentEncodedQuery {
            comps?.percentEncodedQuery = encodedQuery.replacingOccurrences(of: "+", with: "%2B")
        }
        return comps?.url
    }

    private func fetchRemote(query: String, localMatches: [City], seq: Int) {
        guard let url = Self.buildSearchURL(query: query) else {
            DispatchQueue.main.async {
                guard seq == self.seq else { return }
                self.isSearching = false
            }
            return
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 8

        URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            let ok = (response as? HTTPURLResponse).map { (200...299).contains($0.statusCode) } ?? false
            var merged = localMatches
            var offlineMsg: String? = nil

            if ok, let data, let decoded = try? JSONDecoder().decode(GeocodingResp.self, from: data) {
                for item in decoded.results ?? [] {
                    guard let tzId = item.timezone, TimeZone(identifier: tzId) != nil else { continue }
                    let countryLabel = [item.admin1, item.country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
                    let c = City(
                        id: "geo-\(item.id)",
                        name: item.name,
                        country: countryLabel.isEmpty ? (item.country ?? "") : countryLabel,
                        tzId: tzId,
                        lat: (item.latitude * 100).rounded() / 100,
                        lon: (item.longitude * 100).rounded() / 100,
                        aliases: nil
                    )
                    let exists = merged.contains { existing in
                        existing.name.caseInsensitiveCompare(c.name) == .orderedSame
                            && abs(existing.lat - c.lat) < 0.25
                            && abs(existing.lon - c.lon) < 0.25
                    }
                    if !exists { merged.append(c) }
                }
            } else if error != nil || !ok {
                offlineMsg = "Offline search: showing built-in cities"
            }

            DispatchQueue.main.async {
                guard seq == self.seq else { return }
                self.isSearching = false
                self.results = merged
                self.onlineOfflineNote = offlineMsg
            }
        }.resume()
    }
}

// MARK: - Formatting & Weather Icons

func fahrenheit(_ c: Double) -> Double { c * 9 / 5 + 32 }

func lowHigh(_ t: (low: Double, high: Double)?, _ conv: (Double) -> Double = { $0 }) -> String {
    guard let t else { return "– / –" }
    return "\(Int(conv(t.low).rounded()))° / \(Int(conv(t.high).rounded()))°"
}

func conditionSymbol(_ code: Int?, night: Bool) -> String? {
    guard let code else { return nil }
    switch code {
    case 0: return night ? "moon.stars" : "sun.max"
    case 1, 2: return night ? "cloud.moon" : "cloud.sun"
    case 3: return "cloud"
    case 45, 48: return "cloud.fog"
    case 51...57: return "cloud.drizzle"
    case 61...67: return "cloud.rain"
    case 71...77, 85, 86: return "cloud.snow"
    case 80...82: return "cloud.heavyrain"
    case 95...99: return "cloud.bolt.rain"
    default: return "cloud"
    }
}

// MARK: - Carousel

final class Carousel: ObservableObject {
    static let visible = 5
    @Published var offset: Int
    @Published var recentlySwiped = false
    @Published var hovering = false
    private var hideWork: DispatchWorkItem?

    init(offset: Int = 0) {
        self.offset = offset
    }

    func shown(from cities: [City]) -> [City] {
        guard !cities.isEmpty else { return [] }
        if cities.count <= Carousel.visible { return cities }
        return (0..<Carousel.visible).map { cities[(offset + $0).mod(cities.count)] }
    }

    func shift(_ d: Int, count: Int, onChange: ((Int) -> Void)? = nil) {
        guard count > Carousel.visible else { return }
        let next = (offset + d).mod(count)
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            offset = next
        }
        onChange?(next)
        recentlySwiped = true
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.recentlySwiped = false }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: w)
    }

    func clamp(count: Int) {
        if count <= Carousel.visible {
            if offset != 0 { offset = 0 }
        } else {
            let clamped = offset.mod(count)
            if clamped != offset { offset = clamped }
        }
    }
}

extension Int {
    func mod(_ n: Int) -> Int {
        guard n > 0 else { return 0 }
        return ((self % n) + n) % n
    }
}

// MARK: - Colors & Layout Constants

func hex(_ v: UInt32, _ a: Double = 1) -> Color {
    Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
          blue: Double(v & 0xFF) / 255, opacity: a)
}

func mixRGB(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
    let t = max(0, min(1, t))
    func ch(_ s: UInt32) -> (Double, Double, Double) {
        (Double((s >> 16) & 0xFF), Double((s >> 8) & 0xFF), Double(s & 0xFF))
    }
    let (ar, ag, ab) = ch(a), (br, bg, bb) = ch(b)
    let r = UInt32((ar + (br - ar) * t).rounded())
    let g = UInt32((ag + (bg - ag) * t).rounded())
    let bl = UInt32((ab + (bb - ab) * t).rounded())
    return (r << 16) | (g << 8) | bl
}

enum Sky {
    static let top: UInt32 = 0x23306A
    static let mid: UInt32 = 0x1A2252
    static let bottom: UInt32 = 0x121839
}

enum TempScale {
    static let lo = -20.0, hi = 40.0
    static let stops: [(Double, UInt32)] = [
        (-20, 0x7C7CF2), (-8, 0x4F9BF5), (3, 0x45C6C8), (13, 0x8FD45E),
        (22, 0xF2C94C), (30, 0xF29A4A), (40, 0xEB5A57),
    ]
    static func pos(_ c: Double) -> Double { max(0, min(1, (c - lo) / (hi - lo))) }

    static func color(_ c: Double) -> UInt32 {
        if c <= stops[0].0 { return stops[0].1 }
        for i in 1..<stops.count where c <= stops[i].0 {
            let (a, ca) = stops[i - 1], (b, cb) = stops[i]
            return mixRGB(ca, cb, (c - a) / (b - a))
        }
        return stops[stops.count - 1].1
    }

    static func gradient(_ low: Double, _ high: Double) -> Gradient {
        guard high > low + 0.01 else { return Gradient(colors: [hex(color(low)), hex(color(high))]) }
        var s: [Gradient.Stop] = [.init(color: hex(color(low)), location: 0)]
        for (t, _) in stops where t > low && t < high {
            s.append(.init(color: hex(color(t)), location: (t - low) / (high - low)))
        }
        s.append(.init(color: hex(color(high)), location: 1))
        return Gradient(stops: s)
    }
}

enum Grid {
    static let col: CGFloat = 94
    static let height: CGFloat = 164
    static let radius: CGFloat = 20
    static let pad: CGFloat = 11

    static let nameTop: CGFloat = 11, nameH: CGFloat = 14
    static let timeTop: CGFloat = 23, timeH: CGFloat = 30
    static let dateTop: CGFloat = 51, dateH: CGFloat = 11
    static let horizon: CGFloat = 90
    static let upAmp: CGFloat = 19
    static let downAmp: CGFloat = 11
    static let barY: CGFloat = 112, barH: CGFloat = 4
    static let cTop: CGFloat = 123, cH: CGFloat = 15
    static let fTop: CGFloat = 139, fH: CGFloat = 12

    static func cardSize(visibleCount: Int) -> CGSize {
        let cols = max(1, min(Carousel.visible, visibleCount))
        return CGSize(width: col * CGFloat(cols), height: height)
    }
}

enum Phase: Equatable { case day, sunrise, sunset, night }

func phase(_ r: Reading) -> Phase {
    if r.elevation >= 4 { return .day }
    if r.elevation >= -6 { return r.hour < 12 ? .sunrise : .sunset }
    return .night
}

func curveY(_ e: Double) -> CGFloat {
    let rad = Double.pi / 180
    if e >= 0 { return Grid.horizon - Grid.upAmp * CGFloat(sin(min(e, 90) * rad)) }
    return Grid.horizon + Grid.downAmp * CGFloat(pow(min(1, -e / 50), 0.75))
}
