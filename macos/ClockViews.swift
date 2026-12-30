import SwiftUI

struct ColumnLight: View {
    let r: Reading

    var body: some View {
        let y = curveY(r.height)
        ZStack {
            switch phase(r) {
            case .day:
                let k = r.height
                Color.white.opacity(0.025 + 0.045 * k)
                RadialGradient(colors: [hex(0xFFD58A, 0.10 + 0.10 * k), .clear],
                               center: UnitPoint(x: 0.5, y: y / Grid.height),
                               startRadius: 0, endRadius: 52)
            case .sunrise, .sunset:
                let warm: UInt32 = phase(r) == .sunrise ? 0xF4A6A0 : 0xF2804F
                RadialGradient(colors: [hex(warm, 0.30), hex(warm, 0.08), .clear],
                               center: UnitPoint(x: 0.5, y: Grid.horizon / Grid.height),
                               startRadius: 0, endRadius: 58)
                    .scaleEffect(x: 1.25, y: 0.8, anchor: UnitPoint(x: 0.5, y: Grid.horizon / Grid.height))
            case .moonrise:
                RadialGradient(colors: [hex(0xB98AE0, 0.24), hex(0xB98AE0, 0.06), .clear],
                               center: UnitPoint(x: 0.5, y: Grid.horizon / Grid.height),
                               startRadius: 0, endRadius: 52)
                    .scaleEffect(x: 1.25, y: 0.8, anchor: UnitPoint(x: 0.5, y: Grid.horizon / Grid.height))
            case .night:
                Color.black.opacity(0.10 - 0.12 * r.height)
                RadialGradient(colors: [hex(0xA9B4FF, 0.07), .clear],
                               center: UnitPoint(x: 0.5, y: y / Grid.height),
                               startRadius: 0, endRadius: 30)
            }
        }
        .allowsHitTesting(false)
    }
}

struct SunPath: View {
    let heights: [Double]
    let width: CGFloat

    var body: some View {
        Canvas { ctx, size in
            var h = Path()
            h.move(to: CGPoint(x: 0, y: Grid.horizon))
            h.addLine(to: CGPoint(x: size.width, y: Grid.horizon))
            ctx.stroke(h, with: .color(.white.opacity(0.20)), style: StrokeStyle(lineWidth: 0.75, dash: [3, 3]))

            guard !heights.isEmpty else { return }
            var pts = [CGPoint(x: 0, y: curveY(heights[0]))]
            for (i, e) in heights.enumerated() {
                pts.append(CGPoint(x: Grid.col * (CGFloat(i) + 0.5), y: curveY(e)))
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
        .frame(width: width, height: Grid.height)
        .allowsHitTesting(false)
    }
}

/// Plays the horizon animation for `move` seconds, then holds still so it doesn't redraw all hour.
struct TwilightCycle: TimelineSchedule {
    static let move = 4.0, period = 8.0

    static func progress(at date: Date) -> Double {
        let t = date.timeIntervalSinceReferenceDate
        return min(1, (t - (t / period).rounded(.down) * period) / move)
    }

    func entries(from start: Date, mode: TimelineScheduleMode) -> UnfoldFirstSequence<Date> {
        sequence(first: start) { d in
            let t = d.timeIntervalSinceReferenceDate
            let cycle = (t / Self.period).rounded(.down) * Self.period
            let next = t < cycle + Self.move ? min(t + 1 / 30, cycle + Self.move) : cycle + Self.period
            return Date(timeIntervalSinceReferenceDate: next)
        }
    }
}

/// 0 before `a`, 1 after `b`, smooth in between.
private func ramp(_ p: Double, _ a: Double, _ b: Double) -> Double {
    let x = min(1, max(0, (p - a) / (b - a)))
    return 0.5 - 0.5 * cos(Double.pi * x)
}

/// Sun touching the horizon. `lift` = how far the marker's centre currently sits above the horizon line.
struct HorizonSun: View {
    let rising: Bool
    let lift: CGFloat
    let progress: Double

    var body: some View {
        let p = rising ? 1 - progress : progress        // sunrise is the sunset played backwards
        let sink = (lift + 8) * CGFloat(ramp(p, 0, 0.65))
        let back = ramp(p, 0.75, 1)
        let c: (UInt32, UInt32) = rising ? (0xFFE3A0, 0xF8A36E) : (0xFFB36B, 0xEC5F45)
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [hex(c.0), hex(c.1)], startPoint: .top, endPoint: .bottom))
                .frame(width: 13, height: 13)
                .shadow(color: hex(c.1, 0.6), radius: 3.5)
                .offset(y: p < 0.7 ? sink : 0)
                .opacity(p < 0.7 ? 1 : back)
                .frame(width: 26, height: 26)
                .mask(alignment: .top) { Rectangle().frame(width: 26, height: 13 + lift) }
            Capsule()
                .fill(LinearGradient(colors: [.clear, hex(c.1, 0.95), .clear], startPoint: .leading, endPoint: .trailing))
                .frame(width: 26, height: 1.4)
                .offset(y: lift)
        }
        .frame(width: 26, height: 26)
    }
}

/// After 18:00 the last of the sun slips under the horizon and the moon comes up into its place.
/// `drop` = how far the marker's centre currently sits below the horizon line.
struct HorizonMoon: View {
    let drop: CGFloat
    let progress: Double

    var body: some View {
        let p = progress
        let sun = ramp(p, 0, 0.15)
        let moon = p < 0.3 ? 1 - ramp(p, 0, 0.15) : ramp(p, 0.45, 0.75)
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [hex(0xFFB36B), hex(0xEC5F45)], startPoint: .top, endPoint: .bottom))
                .frame(width: 13, height: 13)
                .offset(y: 8 * CGFloat(ramp(p, 0.12, 0.5)))
                .opacity(p < 0.5 ? sun : 0)
                .frame(width: 26, height: 26)
                .mask(alignment: .top) { Rectangle().frame(width: 26, height: 13) }
                .offset(y: -drop)
            MoonGlyph()
                .offset(y: p < 0.3 ? 0 : 9 * CGFloat(1 - ramp(p, 0.45, 1)))
                .opacity(moon)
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
                TimelineView(TwilightCycle()) { HorizonSun(rising: true, lift: lift, progress: TwilightCycle.progress(at: $0.date)) }
            case .sunset:
                TimelineView(TwilightCycle()) { HorizonSun(rising: false, lift: lift, progress: TwilightCycle.progress(at: $0.date)) }
            case .moonrise:
                TimelineView(TwilightCycle()) { HorizonMoon(drop: -lift, progress: TwilightCycle.progress(at: $0.date)) }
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
    var reserveSettingsSpace: Bool = false

    var body: some View {
        let t = w?.today(in: city.tz, at: date)
        let inner = Grid.col - Grid.pad * 2
        ZStack(alignment: .top) {
            HStack(spacing: 3.5) {
                Text(city.name)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if !reserveSettingsSpace, let s = conditionSymbol(w?.code, night: r.isNight) {
                    Image(systemName: s)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(.leading, reserveSettingsSpace ? 4 : 0)
            .padding(.trailing, reserveSettingsSpace ? 26 : 0)
            .frame(width: Grid.col - 8, height: Grid.nameH)
            .offset(y: Grid.nameTop)

            HStack(alignment: .firstTextBaseline, spacing: 0.5) {
                if r.dayShift != 0 {
                    Text(r.dayShift > 0 ? "+" : "−")
                        .font(.system(size: r.ampm == nil ? 18 : 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78))
                }
                Text(r.time)
                    .font(.system(size: r.ampm == nil ? 27 : 22, weight: .semibold).monospacedDigit())
                    .tracking(-0.5)
                    .foregroundStyle(.white)
                if let ampm = r.ampm {
                    Text(ampm)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.76))
                        .padding(.leading, 1)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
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
        .frame(width: Grid.col, height: Grid.height, alignment: .top)
        .background(ColumnLight(r: r))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(city.name) \(r.time) \(r.ampm ?? "") \(r.date) \(r.dayLabel), " + (t.map { "low \(Int($0.low.rounded())), high \(Int($0.high.rounded())) Celsius" } ?? "no temperature"))
    }
}

struct ClockFace: View {
    let date: Date
    @ObservedObject var store: CityStore
    @ObservedObject var model: Carousel
    @ObservedObject var weather: Weather
    var showHoverControls: Bool = false
    var onOpenSettings: (() -> Void)? = nil

    var body: some View {
        let allCities = store.settings.cities
        let shown = model.shown(from: allCities)
        let cardSize = Grid.cardSize(visibleCount: shown.count)
        let readings = shown.map { read($0, at: date, use12Hour: store.settings.use12Hour) }
        let shape = RoundedRectangle(cornerRadius: Grid.radius, style: .continuous)
        let canPage = allCities.count > Carousel.visible

        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, c in
                    CityColumn(city: c, r: readings[i], w: weather.temps[c.id], date: date, reserveSettingsSpace: showHoverControls && i == shown.count - 1)
                        .overlay(alignment: .leading) {
                            if i > 0 { Rectangle().fill(.white.opacity(0.08)).frame(width: 0.5) }
                        }
                        .transition(.opacity)
                }
            }
            SunPath(heights: readings.map(\.height), width: cardSize.width)
            ForEach(Array(readings.enumerated()), id: \.offset) { i, r in
                SkyMarker(r: r)
                    .position(x: Grid.col * (CGFloat(i) + 0.5), y: curveY(r.height))
            }

            if showHoverControls {
                if canPage {
                    HoverCircleButton(systemName: "chevron.left", label: "Previous city") {
                        model.shift(-1, count: allCities.count) { next in
                            store.settings.offset = next
                            store.save()
                        }
                    }
                    .position(x: 16, y: Grid.horizon)

                    HoverCircleButton(systemName: "chevron.right", label: "Next city") {
                        model.shift(1, count: allCities.count) { next in
                            store.settings.offset = next
                            store.save()
                        }
                    }
                    .position(x: cardSize.width - 16, y: Grid.horizon)
                }
                if let onOpenSettings {
                    HoverCircleButton(systemName: "gearshape.fill", label: "Manage Cities & Settings") {
                        onOpenSettings()
                    }
                    .padding(.top, 3)
                    .padding(.trailing, 4)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 1.2), value: date)
        .frame(width: cardSize.width, height: cardSize.height)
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

private struct HoverCircleButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 22, height: 22)
                .background(Circle().fill(hex(0x0E1330, 0.90)))
                .overlay(Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.6))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct ClockView: View {
    @ObservedObject var store: CityStore
    @ObservedObject var model: Carousel
    @ObservedObject var weather: Weather
    var onOpenSettings: () -> Void

    var body: some View {
        TimelineView(.everyMinute) { ctx in
            ClockFace(
                date: ctx.date,
                store: store,
                model: model,
                weather: weather,
                showHoverControls: model.hovering || model.recentlySwiped,
                onOpenSettings: onOpenSettings
            )
        }
        .onHover { model.hovering = $0 }
        .help("Drag to move · Right-click for cities & settings")
    }
}
