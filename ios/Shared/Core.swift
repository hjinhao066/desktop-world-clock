import SwiftUI

// 从 Mac 版 WorldClock.swift 移植：同一套日月轨迹（按当地钟点走）、温度条、配色，去掉 AppKit 和动画，改成小组件能画的静态版。

// MARK: - 数据

struct City: Identifiable, Equatable {
    let id: String
    let name: String
    let tz: TimeZone
    let lat: Double
    let lon: Double
}

func city(_ id: String, _ name: String, _ tz: String, _ lat: Double, _ lon: Double) -> City {
    City(id: id, name: name, tz: TimeZone(identifier: tz)!, lat: lat, lon: lon)
}

/// 中号小组件放 4 个，大号放 5 个（和 Mac 一样）
let allCities: [City] = [
    city("ny", "New York", "America/New_York", 40.71, -74.01),
    city("ldn", "London", "Europe/London", 51.51, -0.13),
    city("dxb", "Dubai", "Asia/Dubai", 25.20, 55.27),
    city("bj", "Beijing", "Asia/Shanghai", 39.90, 116.40),
    city("syd", "Sydney", "Australia/Sydney", -33.87, 151.21),
]

// MARK: - 读数

struct Reading {
    let time: String
    let dayShift: Int
    let hour: Double

    /// 日月高度只看当地几点：12 点 = 1（最高），6 点和 18 点 = 0（地平线），0 点 = -1（最低）
    var height: Double { -cos(hour * Double.pi / 12) }
    var isNight: Bool { !(6..<18).contains(hour) }
}

func read(_ city: City, at date: Date, localTZ: TimeZone = .current) -> Reading {
    var there = Calendar(identifier: .gregorian)
    there.timeZone = city.tz
    let c = there.dateComponents([.year, .month, .day, .hour, .minute], from: date)
    let h = c.hour ?? 0, m = c.minute ?? 0

    var local = Calendar(identifier: .gregorian)
    local.timeZone = localTZ
    let l = local.dateComponents([.year, .month, .day], from: date)
    var diff = 0
    if let a = local.date(from: l),
       let b = local.date(from: DateComponents(year: c.year, month: c.month, day: c.day)) {
        diff = local.dateComponents([.day], from: a, to: b).day ?? 0
    }
    return Reading(time: String(format: "%02d:%02d", h, m), dayShift: diff,
                   hour: Double(h) + Double(m) / 60)
}

// MARK: - 天气（Open-Meteo，免 key）

struct DailyTemps: Codable {
    let dates: [String]
    let maxC: [Double]
    let minC: [Double]
    var code: Int?

    func today(in tz: TimeZone, at date: Date) -> (low: Double, high: Double)? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "yyyy-MM-dd"
        guard let i = dates.firstIndex(of: f.string(from: date)), i < maxC.count, i < minC.count,
              !maxC[i].isNaN, !minC[i].isNaN else { return nil }
        return (minC[i], maxC[i])
    }
}

enum WeatherStore {
    static let key = "WorldClockTemps"

    static func cached() -> [String: DailyTemps] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let t = try? JSONDecoder().decode([String: DailyTemps].self, from: d) else { return [:] }
        return t
    }

    /// 拉一次；失败就回落到上次缓存
    static func fetch() async -> [String: DailyTemps] {
        let list = allCities
        let lat = list.map { String($0.lat) }.joined(separator: ",")
        let lon = list.map { String($0.lon) }.joined(separator: ",")
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&daily=temperature_2m_max,temperature_2m_min&current=weather_code&timezone=auto&forecast_days=3") else { return cached() }
        struct Resp: Decodable {
            struct Daily: Decodable { let time: [String]; let temperature_2m_max: [Double?]; let temperature_2m_min: [Double?] }
            struct Current: Decodable { let weather_code: Int? }
            let daily: Daily
            let current: Current?
        }
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 12
            let (data, _) = try await URLSession.shared.data(for: req)
            let resp: [Resp]
            if let many = try? JSONDecoder().decode([Resp].self, from: data) { resp = many }
            else { resp = [try JSONDecoder().decode(Resp.self, from: data)] }
            guard resp.count == list.count else { return cached() }
            var out: [String: DailyTemps] = [:]
            for (c, r) in zip(list, resp) {
                out[c.id] = DailyTemps(dates: r.daily.time,
                                       maxC: r.daily.temperature_2m_max.map { $0 ?? .nan },
                                       minC: r.daily.temperature_2m_min.map { $0 ?? .nan },
                                       code: r.current?.weather_code)
            }
            if let d = try? JSONEncoder().encode(out) { UserDefaults.standard.set(d, forKey: key) }
            return out
        } catch {
            return cached()
        }
    }
}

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

// MARK: - 颜色

func hex(_ v: UInt32, _ a: Double = 1) -> Color {
    Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
          blue: Double(v & 0xFF) / 255, opacity: a)
}

func mixRGB(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
    let t = max(0, min(1, t))
    func ch(_ s: UInt32) -> (Double, Double, Double) { (Double((s >> 16) & 0xFF), Double((s >> 8) & 0xFF), Double(s & 0xFF)) }
    let (ar, ag, ab) = ch(a), (br, bg, bb) = ch(b)
    let r = UInt32((ar + (br - ar) * t).rounded()), g = UInt32((ag + (bg - ag) * t).rounded()), bl = UInt32((ab + (bb - ab) * t).rounded())
    return (r << 16) | (g << 8) | bl
}

enum Sky {
    static let top: UInt32 = 0x23306A
    static let mid: UInt32 = 0x1A2252
    static let bottom: UInt32 = 0x121839
    static var gradient: LinearGradient {
        LinearGradient(colors: [hex(top), hex(mid), hex(bottom)], startPoint: .top, endPoint: .bottom)
    }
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

// MARK: - 布局：纵向坐标沿用 Mac 版（设计高 164），列宽按小组件实际宽度算

enum Grid {
    static let height: CGFloat = 164
    static let pad: CGFloat = 10

    static let nameTop: CGFloat = 13, nameH: CGFloat = 14
    static let timeTop: CGFloat = 28, timeH: CGFloat = 31
    static let horizon: CGFloat = 89
    static let upAmp: CGFloat = 22
    static let downAmp: CGFloat = 12
    static let barY: CGFloat = 113, barH: CGFloat = 4
    static let cTop: CGFloat = 124, cH: CGFloat = 15
    static let fTop: CGFloat = 140, fH: CGFloat = 12
}

enum Phase { case day, sunrise, sunset, moonrise, night }

func phase(_ r: Reading) -> Phase {
    switch r.hour {
    case 6..<7: return .sunrise
    case 7..<17: return .day
    case 17..<18: return .sunset
    case 18..<19: return .moonrise
    default: return .night
    }
}

func curveY(_ height: Double) -> CGFloat {
    Grid.horizon - (height >= 0 ? Grid.upAmp : Grid.downAmp) * CGFloat(height)
}

// MARK: - 视图

struct ColumnLight: View {
    let r: Reading

    var body: some View {
        let y = curveY(r.height)
        ZStack {
            switch phase(r) {
            case .day:
                let k = r.height
                Color.white.opacity(0.025 + 0.045 * k)
                RadialGradient(colors: [hex(0xFFD58A, 0.10 + 0.10 * k), .clear], center: UnitPoint(x: 0.5, y: y / Grid.height),
                               startRadius: 0, endRadius: 52)
            case .sunrise, .sunset:
                let warm: UInt32 = phase(r) == .sunrise ? 0xF4A6A0 : 0xF2804F
                RadialGradient(colors: [hex(warm, 0.30), hex(warm, 0.08), .clear],
                               center: UnitPoint(x: 0.5, y: Grid.horizon / Grid.height), startRadius: 0, endRadius: 58)
                    .scaleEffect(x: 1.25, y: 0.8, anchor: UnitPoint(x: 0.5, y: Grid.horizon / Grid.height))
            case .moonrise:
                RadialGradient(colors: [hex(0xB98AE0, 0.24), hex(0xB98AE0, 0.06), .clear],
                               center: UnitPoint(x: 0.5, y: Grid.horizon / Grid.height), startRadius: 0, endRadius: 52)
                    .scaleEffect(x: 1.25, y: 0.8, anchor: UnitPoint(x: 0.5, y: Grid.horizon / Grid.height))
            case .night:
                Color.black.opacity(0.10 - 0.12 * r.height)
                RadialGradient(colors: [hex(0xA9B4FF, 0.07), .clear], center: UnitPoint(x: 0.5, y: y / Grid.height),
                               startRadius: 0, endRadius: 30)
            }
        }
    }
}

struct SunPath: View {
    let heights: [Double]
    let col: CGFloat

    var body: some View {
        Canvas { ctx, size in
            var h = Path()
            h.move(to: CGPoint(x: 0, y: Grid.horizon))
            h.addLine(to: CGPoint(x: size.width, y: Grid.horizon))
            ctx.stroke(h, with: .color(.white.opacity(0.20)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))

            guard !heights.isEmpty else { return }
            var pts = [CGPoint(x: 0, y: curveY(heights[0]))]
            for (i, e) in heights.enumerated() {
                pts.append(CGPoint(x: col * (CGFloat(i) + 0.5), y: curveY(e)))
            }
            pts.append(CGPoint(x: size.width, y: curveY(heights[heights.count - 1])))

            var p = Path()
            p.move(to: pts[0])
            for i in 0..<(pts.count - 1) {
                let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, pts.count - 1)]
                let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
                let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
                p.addCurve(to: p2, control1: c1, control2: c2)
            }
            let top = Grid.horizon - Grid.upAmp, bottom = Grid.horizon + Grid.downAmp
            let f = { (y: CGFloat) in Double((y - top) / (bottom - top)) }
            let shade = GraphicsContext.Shading.linearGradient(
                Gradient(stops: [
                    .init(color: hex(0xFFDB8A), location: 0),
                    .init(color: hex(0xF6AE72), location: f(Grid.horizon - 3)),
                    .init(color: hex(0xB4A2F2), location: f(Grid.horizon + 2)),
                    .init(color: hex(0x7F8EF6), location: 1),
                ]),
                startPoint: CGPoint(x: 0, y: top), endPoint: CGPoint(x: 0, y: bottom))
            ctx.drawLayer { g in
                g.addFilter(.blur(radius: 2.5))
                g.opacity = 0.45
                g.stroke(p, with: shade, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            }
            ctx.stroke(p, with: shade, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
    }
}

/// 日出/日落：小组件不能连续播动画，太阳按真实分钟一点点贴近或离开地平线，箭头指升还是落。
/// lift = 太阳中心现在比地平线高多少
struct HorizonSun: View {
    let rising: Bool
    let lift: CGFloat

    var body: some View {
        let c: (UInt32, UInt32) = rising ? (0xFFE3A0, 0xF8A36E) : (0xFFB36B, 0xEC5F45)
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [hex(c.0), hex(c.1)], startPoint: .top, endPoint: .bottom))
                .frame(width: 13, height: 13)
                .shadow(color: hex(c.1, 0.6), radius: 3.5)
                .frame(width: 26, height: 26)
                .mask(alignment: .top) { Rectangle().frame(width: 26, height: 13 + lift) }
            Capsule()
                .fill(LinearGradient(colors: [.clear, hex(c.1, 0.95), .clear], startPoint: .leading, endPoint: .trailing))
                .frame(width: 26, height: 1.4)
                .offset(y: lift)
            Image(systemName: rising ? "chevron.up" : "chevron.down")
                .font(.system(size: 6.5, weight: .heavy))
                .foregroundStyle(hex(c.1))
                .offset(x: 12, y: lift - 7)
        }
        .frame(width: 26, height: 26)
    }
}

/// 18 点到 19 点：剩下的半个太阳先沉下去，月亮再从下面升上来。
/// drop = 月亮现在比地平线低多少；progress = 这一小时走了多少（0 到 1）
struct HorizonMoon: View {
    let drop: CGFloat
    let progress: Double

    private func ramp(_ a: Double, _ b: Double) -> Double {
        0.5 - 0.5 * cos(Double.pi * min(1, max(0, (progress - a) / (b - a))))
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [hex(0xFFB36B), hex(0xEC5F45)], startPoint: .top, endPoint: .bottom))
                .frame(width: 13, height: 13)
                .offset(y: 7 * CGFloat(min(1, progress / 0.35)))
                .frame(width: 26, height: 26)
                .mask(alignment: .top) { Rectangle().frame(width: 26, height: 13) }
                .offset(y: -drop)
            MoonGlyph()
                .offset(y: 9 * CGFloat(1 - ramp(0.1, 0.75)))
                .opacity(ramp(0.1, 0.3))
        }
        .frame(width: 26, height: 26)
    }
}

struct MoonGlyph: View {
    var body: some View {
        Image(systemName: "moon.fill")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(hex(0xE6E9FF))
            .shadow(color: hex(0xB5BEFF, 0.5), radius: 3)
    }
}

struct SkyMarker: View {
    let r: Reading

    var body: some View {
        let lift = Grid.horizon - curveY(r.height)
        Group {
            switch phase(r) {
            case .day:
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(hex(0xFFE29C))
                    .shadow(color: hex(0xFFC960, 0.55), radius: 3)
            case .sunrise:
                HorizonSun(rising: true, lift: lift)
            case .sunset:
                HorizonSun(rising: false, lift: lift)
            case .moonrise:
                HorizonMoon(drop: -lift, progress: r.hour - 18)
            case .night:
                MoonGlyph()
            }
        }
        .frame(width: 26, height: 26)
    }
}

struct TempBar: View {
    let t: (low: Double, high: Double)?
    let width: CGFloat

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.10))
            Rectangle().fill(.white.opacity(0.28))
                .frame(width: 1, height: Grid.barH + 4)
                .offset(x: width * CGFloat(TempScale.pos(0)) - 0.5)
            if let t {
                let a = width * CGFloat(TempScale.pos(t.low))
                let b = width * CGFloat(TempScale.pos(t.high))
                let w = max(b - a, Grid.barH + 2)
                Capsule()
                    .fill(LinearGradient(gradient: TempScale.gradient(t.low, t.high), startPoint: .leading, endPoint: .trailing))
                    .frame(width: w)
                    .offset(x: min(a, width - w))
            }
        }
        .frame(width: width, height: Grid.barH)
    }
}

struct CityColumn: View {
    let city: City
    let r: Reading
    let w: DailyTemps?
    let date: Date
    let col: CGFloat

    var body: some View {
        let t = w?.today(in: city.tz, at: date)
        let inner = col - Grid.pad * 2
        ZStack(alignment: .top) {
            HStack(spacing: 3) {
                Text(city.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let s = conditionSymbol(w?.code, night: r.isNight) {
                    Image(systemName: s)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: col - 6, height: Grid.nameH)
            .offset(y: Grid.nameTop)

            HStack(alignment: .firstTextBaseline, spacing: 0.5) {
                if r.dayShift != 0 {
                    Text(r.dayShift > 0 ? "+" : "−")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78))
                }
                Text(r.time)
                    .font(.system(size: 26, weight: .semibold).monospacedDigit())
                    .tracking(-0.6)
                    .foregroundStyle(.white)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: col - 4, height: Grid.timeH)
            .offset(y: Grid.timeTop)

            TempBar(t: t, width: inner)
                .offset(y: Grid.barY)

            Text(lowHigh(t))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: col - 6, height: Grid.cH)
                .offset(y: Grid.cTop)

            Text(lowHigh(t, fahrenheit))
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(hex(0xC9D0F2, 0.72))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: col - 6, height: Grid.fH)
                .offset(y: Grid.fTop)
        }
        .frame(width: col, height: Grid.height, alignment: .top)
        .background(ColumnLight(r: r))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(city.name) \(r.time), " + (t.map { "low \(Int($0.low.rounded())), high \(Int($0.high.rounded())) Celsius" } ?? "no temperature"))
    }
}

/// 整块表盘：设计高 164，宽度按实际比例换算后整体缩放，铺满小组件
struct ClockFace: View {
    let date: Date
    let cities: [City]
    let temps: [String: DailyTemps]

    var body: some View {
        GeometryReader { geo in
            let s = geo.size.height / Grid.height
            let designW = geo.size.width / max(s, 0.01)
            let col = designW / CGFloat(max(cities.count, 1))
            let readings = cities.map { read($0, at: date) }
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Array(cities.enumerated()), id: \.element.id) { i, c in
                        CityColumn(city: c, r: readings[i], w: temps[c.id], date: date, col: col)
                            .overlay(alignment: .leading) {
                                if i > 0 { Rectangle().fill(.white.opacity(0.08)).frame(width: 0.5) }
                            }
                    }
                }
                SunPath(heights: readings.map(\.height), col: col)
                ForEach(Array(readings.enumerated()), id: \.offset) { i, r in
                    SkyMarker(r: r)
                        .position(x: col * (CGFloat(i) + 0.5), y: curveY(r.height))
                }
            }
            .frame(width: designW, height: Grid.height)
            .scaleEffect(s, anchor: .topLeading)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }
}
