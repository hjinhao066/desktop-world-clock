import AppKit
import SwiftUI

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

var cities: [City] = [
    city("ny", "New York", "America/New_York", 40.71, -74.01),
    city("ldn", "London", "Europe/London", 51.51, -0.13),
    city("dxb", "Dubai", "Asia/Dubai", 25.20, 55.27),
    city("bj", "Beijing", "Asia/Shanghai", 39.90, 116.40),
    city("syd", "Sydney", "Australia/Sydney", -33.87, 151.21),
]

// MARK: - 太阳高度角（NOAA 简化式，误差 < 1°，够画图）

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
    let alt = asin(sin(lat * rad) * sin(dec) + cos(lat * rad) * cos(dec) * cos(ha))
    return alt / rad
}

// MARK: - 读数

struct Reading {
    let time: String
    let date: String         // 当地日期，纯数字 月/日，如 12/10
    let dayShift: Int        // 相对本地今天：+1 明天、-1 昨天
    let hour: Double         // 当地小时（含分钟）
    let elevation: Double    // 太阳高度角，度

    var dayLabel: String {
        switch dayShift {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        default: return dayShift > 0 ? "+\(dayShift) days" : "\(dayShift) days"
        }
    }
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
    return Reading(time: String(format: "%02d:%02d", h, m),
                   date: "\(c.month ?? 0)/\(c.day ?? 0)", dayShift: diff,
                   hour: Double(h) + Double(m) / 60,
                   elevation: solarElevation(lat: city.lat, lon: city.lon, at: date))
}

// MARK: - 天气：当地今天最高/最低温 + 当前天气（Open-Meteo，免 key）

struct DailyTemps: Codable {
    let dates: [String]      // yyyy-MM-dd，城市当地日期
    let maxC: [Double]
    let minC: [Double]
    var code: Int?           // 当前天气 WMO 代码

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

final class Weather: ObservableObject {
    @Published var temps: [String: DailyTemps]
    private let key = "WorldClockTemps"
    private var timer: Timer?

    init(load: Bool = true) {
        if load, let d = UserDefaults.standard.data(forKey: key),
           let t = try? JSONDecoder().decode([String: DailyTemps].self, from: d) {
            temps = t
        } else {
            temps = [:]
        }
    }

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in self?.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self?.refresh() }
        }
    }

    func refresh() {
        let list = cities
        let lat = list.map { String($0.lat) }.joined(separator: ",")
        let lon = list.map { String($0.lon) }.joined(separator: ",")
        guard let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&daily=temperature_2m_max,temperature_2m_min&current=weather_code&timezone=auto&forecast_days=3") else { return }
        struct Resp: Decodable {
            struct Daily: Decodable { let time: [String]; let temperature_2m_max: [Double?]; let temperature_2m_min: [Double?] }
            struct Current: Decodable { let weather_code: Int? }
            let daily: Daily
            let current: Current?
        }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self, let data else { return }
            let resp: [Resp]
            if let many = try? JSONDecoder().decode([Resp].self, from: data) { resp = many }
            else if let one = try? JSONDecoder().decode(Resp.self, from: data) { resp = [one] }
            else { return }
            guard resp.count == list.count else { return }
            var out: [String: DailyTemps] = [:]
            for (c, r) in zip(list, resp) {
                out[c.id] = DailyTemps(dates: r.daily.time,
                                       maxC: r.daily.temperature_2m_max.map { $0 ?? .nan },
                                       minC: r.daily.temperature_2m_min.map { $0 ?? .nan },
                                       code: r.current?.weather_code)
            }
            DispatchQueue.main.async {
                self.temps = out
                if let d = try? JSONEncoder().encode(out) { UserDefaults.standard.set(d, forKey: self.key) }
            }
        }.resume()
    }
}

func fahrenheit(_ c: Double) -> Double { c * 9 / 5 + 32 }

/// 低 / 高，和温度条左低右高同一顺序
func lowHigh(_ t: (low: Double, high: Double)?, _ conv: (Double) -> Double = { $0 }) -> String {
    guard let t else { return "– / –" }
    return "\(Int(conv(t.low).rounded()))° / \(Int(conv(t.high).rounded()))°"
}

/// WMO 天气代码 → 系统线条图标；夜里晴/少云换成月亮版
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

// MARK: - 轮播（城市多于一屏时才可滑）

final class Carousel: ObservableObject {
    static let visible = 5
    @Published var offset: Int
    @Published var recentlySwiped = false
    @Published var hovering = false
    private var hideWork: DispatchWorkItem?

    init(offset: Int = UserDefaults.standard.integer(forKey: "WorldClockOffset")) {
        self.offset = cities.count > Carousel.visible ? offset : 0
    }

    var shown: [City] {
        (0..<min(Carousel.visible, cities.count)).map { cities[(offset + $0).mod(cities.count)] }
    }

    func shift(_ d: Int) {
        guard cities.count > Carousel.visible else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            offset = (offset + d).mod(cities.count)
        }
        UserDefaults.standard.set(offset, forKey: "WorldClockOffset")
        recentlySwiped = true
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.recentlySwiped = false }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: w)
    }
}

extension Int {
    func mod(_ n: Int) -> Int { ((self % n) + n) % n }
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
    // 整块面板：深靛蓝玻璃感，上亮下沉
    static let top: UInt32 = 0x23306A
    static let mid: UInt32 = 0x1A2252
    static let bottom: UInt32 = 0x121839
}

/// 温度色带：冷紫蓝 → 青 → 绿 → 黄 → 橙 → 红
enum TempScale {
    static let lo = -20.0, hi = 40.0      // 固定刻度：所有城市同一把尺，左冷右热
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

    /// 从 low 到 high 这一段的渐变（带上中间经过的色标）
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

// MARK: - 布局（纵向坐标全部写死，曲线和文字对齐；总高 164 与系统小组件同高）

enum Grid {
    static let card = CGSize(width: 470, height: 164)
    static let n = Carousel.visible
    static let col = card.width / CGFloat(n)        // 94
    static let radius: CGFloat = 20
    static let pad: CGFloat = 11

    static let nameTop: CGFloat = 11, nameH: CGFloat = 14
    static let timeTop: CGFloat = 23, timeH: CGFloat = 30
    static let dateTop: CGFloat = 51, dateH: CGFloat = 11
    static let horizon: CGFloat = 90
    static let upAmp: CGFloat = 19                  // 太阳最高处离地平线（让出日期那一行）
    static let downAmp: CGFloat = 11                // 夜最深时月亮沉到地平线下多少
    static let barY: CGFloat = 112, barH: CGFloat = 4
    static let cTop: CGFloat = 123, cH: CGFloat = 15
    static let fTop: CGFloat = 139, fH: CGFloat = 12
}

enum Phase { case day, sunrise, sunset, night }

func phase(_ r: Reading) -> Phase {
    if r.elevation >= 4 { return .day }
    if r.elevation >= -6 { return r.hour < 12 ? .sunrise : .sunset }
    return .night
}

/// 高度角 → 曲线上的 y：白天按 sin 抬升；夜里越深月亮越往下沉
func curveY(_ e: Double) -> CGFloat {
    let rad = Double.pi / 180
    if e >= 0 { return Grid.horizon - Grid.upAmp * CGFloat(sin(min(e, 90) * rad)) }
    return Grid.horizon + Grid.downAmp * CGFloat(pow(min(1, -e / 50), 0.75))
}

// MARK: - 天光：每列按太阳状态打一层光（白天暖光晕、晨昏地平线霞光、深夜压暗）

struct ColumnLight: View {
    let r: Reading

    var body: some View {
        let y = curveY(r.elevation)
        let e = r.elevation
        ZStack {
            switch phase(r) {
            case .day:
                let k = sin(min(e, 90) * Double.pi / 180)
                Color.white.opacity(0.025 + 0.045 * k)
                RadialGradient(colors: [hex(0xFFD58A, 0.10 + 0.10 * k), .clear], center: UnitPoint(x: 0.5, y: y / Grid.card.height),
                               startRadius: 0, endRadius: 52)
            case .sunrise, .sunset:
                let warm: UInt32 = phase(r) == .sunrise ? 0xF4A6A0 : 0xF2804F
                RadialGradient(colors: [hex(warm, 0.30), hex(warm, 0.08), .clear],
                               center: UnitPoint(x: 0.5, y: Grid.horizon / Grid.card.height), startRadius: 0, endRadius: 58)
                    .scaleEffect(x: 1.25, y: 0.8, anchor: UnitPoint(x: 0.5, y: Grid.horizon / Grid.card.height))
            case .night:
                Color.black.opacity(0.10 + 0.12 * min(1, -e / 40))
                RadialGradient(colors: [hex(0xA9B4FF, 0.07), .clear], center: UnitPoint(x: 0.5, y: y / Grid.card.height),
                               startRadius: 0, endRadius: 30)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 太阳轨迹

struct SunPath: View {
    let elevations: [Double]

    var body: some View {
        Canvas { ctx, size in
            var h = Path()
            h.move(to: CGPoint(x: 0, y: Grid.horizon))
            h.addLine(to: CGPoint(x: size.width, y: Grid.horizon))
            ctx.stroke(h, with: .color(.white.opacity(0.20)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))

            guard !elevations.isEmpty else { return }
            var pts = [CGPoint(x: 0, y: curveY(elevations[0]))]
            for (i, e) in elevations.enumerated() {
                pts.append(CGPoint(x: Grid.col * (CGFloat(i) + 0.5), y: curveY(e)))
            }
            pts.append(CGPoint(x: size.width, y: curveY(elevations[elevations.count - 1])))

            // Catmull-Rom 平滑穿过每个城市的点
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
            // 柔光一层 + 实线一层
            ctx.drawLayer { g in
                g.addFilter(.blur(radius: 2.5))
                g.opacity = 0.45
                g.stroke(p, with: shade, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            }
            ctx.stroke(p, with: shade, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        .frame(width: Grid.card.width, height: Grid.card.height)
        .allowsHitTesting(false)
    }
}

/// 日出/日落：半个太阳从地平线升起或沉下去，循环播放；只有正在日出日落的城市才动
struct HorizonSun: View {
    let rising: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { tl in
            let period = 3.2
            let t = tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            let ease = 0.5 - 0.5 * cos(Double.pi * t)
            let dy = rising ? 5 - 9 * ease : -4 + 9 * ease          // 正值 = 往下
            let fade = min(1, t * 6, (1 - t) * 6)
            let c: (UInt32, UInt32) = rising ? (0xFFE3A0, 0xF8A36E) : (0xFFB36B, 0xEC5F45)
            ZStack {
                // 地平线以上才看得见：上半截做遮罩，太阳从下面钻出来 / 沉下去
                Circle()
                    .fill(LinearGradient(colors: [hex(c.0), hex(c.1)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 11, height: 11)
                    .shadow(color: hex(c.1, 0.5), radius: 3)
                    .offset(y: dy)
                    .opacity(0.35 + 0.65 * fade)
                    .frame(width: 24, height: 24)
                    .mask(alignment: .top) { Rectangle().frame(width: 24, height: 12) }
                Capsule()
                    .fill(LinearGradient(colors: [.clear, hex(c.1, 0.9), .clear], startPoint: .leading, endPoint: .trailing))
                    .frame(width: 20, height: 1.2)
                Image(systemName: rising ? "chevron.up" : "chevron.down")
                    .font(.system(size: 6.5, weight: .heavy))
                    .foregroundStyle(hex(c.1))
                    .offset(x: 11, y: -7 + (rising ? -1.5 : 1.5) * ease)
                    .opacity(fade)
            }
            .frame(width: 24, height: 24)
        }
    }
}

/// 曲线上的标记：高太阳带光芒，低太阳是暖色圆点，晨昏是升/落动画，夜里是弯月
struct SkyMarker: View {
    let r: Reading

    var body: some View {
        let e = r.elevation
        Group {
            switch phase(r) {
            case .day where e >= 15:
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(hex(0xFFE29C))
                    .shadow(color: hex(0xFFC960, 0.55), radius: 3)
            case .day:
                Circle()
                    .fill(LinearGradient(colors: [hex(0xFFE9B2), hex(0xF6C46A)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 9, height: 9)
                    .shadow(color: hex(0xFFC960, 0.5), radius: 3)
            case .sunrise:
                HorizonSun(rising: true)
            case .sunset:
                HorizonSun(rising: false)
            case .night:
                Image(systemName: "moon.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(hex(0xE6E9FF))
                    .shadow(color: hex(0xB5BEFF, 0.5), radius: 3)
            }
        }
        .frame(width: 24, height: 24)
    }
}

/// 温度条：固定 -20…40°C 刻度，所有城市同一把尺；0°C 处一道细刻度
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

    var body: some View {
        let t = w?.today(in: city.tz, at: date)
        let night = r.elevation < -0.83
        let inner = Grid.col - Grid.pad * 2
        ZStack(alignment: .top) {
            HStack(spacing: 3.5) {
                Text(city.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let s = conditionSymbol(w?.code, night: night) {
                    Image(systemName: s)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: Grid.col - 8, height: Grid.nameH)
            .offset(y: Grid.nameTop)

            // 比我们快一天前面加 +，慢一天加 −，同一天不加
            HStack(alignment: .firstTextBaseline, spacing: 0.5) {
                if r.dayShift != 0 {
                    Text(r.dayShift > 0 ? "+" : "−")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78))
                }
                Text(r.time)
                    .font(.system(size: 27, weight: .semibold).monospacedDigit())
                    .tracking(-0.5)
                    .foregroundStyle(.white)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(width: Grid.col - 4, height: Grid.timeH)
                .offset(y: Grid.timeTop)

            Text(r.date)
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                .foregroundStyle(hex(0xC9D0F2, 0.62))
                .lineLimit(1)
                .frame(width: Grid.col - 6, height: Grid.dateH)
                .offset(y: Grid.dateTop)

            TempBar(t: t, width: inner)
                .offset(y: Grid.barY)

            Text(lowHigh(t))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: Grid.col - 6, height: Grid.cH)
                .offset(y: Grid.cTop)

            Text(lowHigh(t, fahrenheit))
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(hex(0xC9D0F2, 0.72))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: Grid.col - 6, height: Grid.fH)
                .offset(y: Grid.fTop)
        }
        .frame(width: Grid.col, height: Grid.card.height, alignment: .top)
        .background(ColumnLight(r: r))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(city.name) \(r.time) \(r.date) \(r.dayLabel), " + (t.map { "low \(Int($0.low.rounded())), high \(Int($0.high.rounded())) Celsius" } ?? "no temperature"))
    }
}

struct ClockFace: View {
    let date: Date
    @ObservedObject var model: Carousel
    @ObservedObject var weather: Weather
    var showPager: Bool = false

    var body: some View {
        let shown = model.shown
        let readings = shown.map { read($0, at: date) }
        let shape = RoundedRectangle(cornerRadius: Grid.radius, style: .continuous)
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, c in
                    CityColumn(city: c, r: readings[i], w: weather.temps[c.id], date: date)
                        .overlay(alignment: .leading) {
                            if i > 0 { Rectangle().fill(.white.opacity(0.08)).frame(width: 0.5) }
                        }
                        .transition(.opacity)
                }
            }
            SunPath(elevations: readings.map(\.elevation))
            ForEach(Array(readings.enumerated()), id: \.offset) { i, r in
                SkyMarker(r: r)
                    .position(x: Grid.col * (CGFloat(i) + 0.5),
                              y: phase(r) == .sunrise || phase(r) == .sunset ? Grid.horizon : curveY(r.elevation))
            }
        }
        .animation(.easeInOut(duration: 1.2), value: date)
        .frame(width: Grid.card.width, height: Grid.card.height)
        .background(
            shape.fill(LinearGradient(colors: [hex(Sky.top), hex(Sky.mid), hex(Sky.bottom)], startPoint: .top, endPoint: .bottom))
        )
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(LinearGradient(colors: [hex(0xC8D2FF, 0.34), hex(0xC8D2FF, 0.10)], startPoint: .top, endPoint: .bottom),
                               lineWidth: 0.75)
        )
    }
}

struct ClockView: View {
    @ObservedObject var model: Carousel
    @ObservedObject var weather: Weather

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            ClockFace(date: ctx.date, model: model, weather: weather, showPager: model.hovering || model.recentlySwiped)
        }
        .onHover { model.hovering = $0 }
        .help("Drag to move")
    }
}

/// 接收触控板双指左右滑 / 鼠标滚轮，切换城市
final class SwipeHostingView: NSHostingView<ClockView> {
    var model: Carousel!
    private var accum: CGFloat = 0
    private var fired = false

    override func scrollWheel(with e: NSEvent) {
        if !e.momentumPhase.isEmpty { return }
        if e.phase.isEmpty {
            let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
            if d != 0 { model.shift(d > 0 ? -1 : 1) }
            return
        }
        if e.phase.contains(.began) { accum = 0; fired = false }
        accum += e.scrollingDeltaX
        if !fired && abs(accum) > 25 {
            model.shift(accum > 0 ? -1 : 1)
            fired = true
        }
        if e.phase.contains(.ended) || e.phase.contains(.cancelled) { accum = 0; fired = false }
    }
}

// MARK: - 窗口

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    let size = NSSize(width: Grid.card.width, height: Grid.card.height)
    let model = Carousel()
    let weather = Weather()
    let key = "WorldClockOrigin"

    func defaultOrigin() -> NSPoint {
        let primary = NSScreen.screens.first?.frame ?? .zero
        return NSPoint(x: primary.minX + 376, y: primary.maxY - 229 - size.height)
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        var origin = defaultOrigin()
        if let s = UserDefaults.standard.string(forKey: key) {
            let p = NSPointFromString(s)
            if NSScreen.screens.contains(where: { $0.frame.intersects(NSRect(origin: p, size: size)) }) { origin = p }
        }
        window = NSWindow(contentRect: NSRect(origin: origin, size: size),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 2)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.title = "WorldClock"
        let host = SwipeHostingView(rootView: ClockView(model: model, weather: weather))
        host.model = model
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.orderFrontRegardless()
        weather.start()
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
            guard let self else { return }
            UserDefaults.standard.set(NSStringFromPoint(self.window.frame.origin), forKey: self.key)
        }
    }
}

// MARK: - 离屏渲染（自检用）：WorldClock --render out.png dark|light 2026-12-06T09:52:00-08:00 [offset]
// 环境变量：STRESS=1 换一组长城市名；COLD=1 用假的极端温度数据；NOCACHE=1 不读缓存

@MainActor
func renderSnapshot(_ args: [String]) {
    let out = args[2]
    let scheme: ColorScheme = args[3] == "light" ? .light : .dark
    let iso = ISO8601DateFormatter()
    let date = iso.date(from: args[4]) ?? Date()
    let offset = args.count > 5 ? Int(args[5]) ?? 0 : 0
    let env = ProcessInfo.processInfo.environment
    if env["STRESS"] != nil {
        cities = [
            city("la", "Los Angeles", "America/Los_Angeles", 34.05, -118.24),
            city("ams", "Amsterdam", "Europe/Amsterdam", 52.37, 4.90),
            city("sp", "São Paulo", "America/Sao_Paulo", -23.55, -46.63),
            city("sg", "Singapore", "Asia/Singapore", 1.35, 103.82),
            city("akl", "Auckland", "Pacific/Auckland", -36.85, 174.76),
        ]
    }
    let weather = Weather(load: env["NOCACHE"] == nil && env["STRESS"] == nil)
    if env["COLD"] != nil {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .gmt
        let ds = (-1...1).map { f.string(from: date.addingTimeInterval(Double($0) * 86400)) }
        let ranges: [(Double, Double)] = [(-23.6, -12.4), (-2, 4), (8, 14), (24, 31), (36, 47)]
        let codes = [71, 61, 3, 0, 95]
        for (i, c) in cities.enumerated() {
            let r = ranges[i % ranges.count]
            weather.temps[c.id] = DailyTemps(dates: ds, maxC: [r.1, r.1, r.1], minC: [r.0, r.0, r.0], code: codes[i % codes.count])
        }
    } else if weather.temps.isEmpty || weather.temps.values.contains(where: { $0.code == nil }) {
        weather.refresh()
        let until = Date().addingTimeInterval(10)
        while (weather.temps.isEmpty || weather.temps.values.contains(where: { $0.code == nil })) && Date() < until {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
    }
    let view = ClockFace(date: date, model: Carousel(offset: offset), weather: weather, showPager: args.count > 6)
        .environment(\.colorScheme, scheme)
        .padding(24)
        .background(scheme == .dark ? Color(red: 0.30, green: 0.33, blue: 0.42) : Color(red: 0.86, green: 0.80, blue: 0.74))
    let r = ImageRenderer(content: view)
    r.scale = 2
    guard let img = r.nsImage, let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else {
        print("render failed"); exit(1)
    }
    try! png.write(to: URL(fileURLWithPath: out))
    print("wrote \(out)")
}

@main
struct Main {
    static func main() {
        let args = CommandLine.arguments
        if args.count >= 5 && args[1] == "--render" {
            MainActor.assumeIsolated { renderSnapshot(args) }
            return
        }
        let app = NSApplication.shared
        let d = AppDelegate()
        app.delegate = d
        app.run()
    }
}
