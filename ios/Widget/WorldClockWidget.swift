import SwiftUI
import WidgetKit

struct ClockEntry: TimelineEntry {
    let date: Date
    let temps: [String: DailyTemps]
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> ClockEntry {
        ClockEntry(date: .now, temps: WeatherStore.cached())
    }

    func getSnapshot(in context: Context, completion: @escaping (ClockEntry) -> Void) {
        completion(ClockEntry(date: .now, temps: WeatherStore.cached()))
    }

    /// 每分钟一帧排 3 小时；系统到期后再来要，顺带重拉天气（Open-Meteo 30 分钟一更，3 小时够用）
    func getTimeline(in context: Context, completion: @escaping (Timeline<ClockEntry>) -> Void) {
        Task {
            let temps = await WeatherStore.fetch()
            let cal = Calendar.current
            let start = cal.date(bySetting: .second, value: 0, of: .now) ?? .now
            let minuteStart = cal.dateInterval(of: .minute, for: .now)?.start ?? start
            let entries = (0..<180).compactMap { i in
                cal.date(byAdding: .minute, value: i, to: minuteStart).map { ClockEntry(date: $0, temps: temps) }
            }
            completion(Timeline(entries: entries, policy: .atEnd))
        }
    }
}

struct WorldClockWidgetView: View {
    let entry: ClockEntry

    var body: some View {
        ClockFace(date: entry.date, cities: Array(allCities.prefix(WidgetLayout.cityCount)), temps: entry.temps)
            .containerBackground(for: .widget) { Sky.gradient }
    }
}

enum WidgetLayout {
    static let cityCount = 5
}

struct WorldClockWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WorldClock", provider: Provider()) { entry in
            WorldClockWidgetView(entry: entry)
        }
        .configurationDisplayName("World Clock")
        .description("New York, London, Dubai, Beijing, Sydney: time, sun path, today's temps.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

@main
struct WorldClockWidgetBundle: WidgetBundle {
    var body: some Widget {
        WorldClockWidget()
    }
}
