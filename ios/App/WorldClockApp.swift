import SwiftUI
import WidgetKit

// 宿主 App：只为装小组件用。打开时预览一下表盘、顺手拉一次天气并刷新小组件。

@main
struct WorldClockApp: App {
    var body: some Scene {
        WindowGroup { HomeView() }
    }
}

struct HomeView: View {
    @State private var temps = WeatherStore.cached()

    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.07, blue: 0.13).ignoresSafeArea()
            VStack(spacing: 28) {
                TimelineView(.everyMinute) { ctx in
                    ClockFace(date: ctx.date, cities: Array(allCities), temps: temps)
                        .background(Sky.gradient)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .frame(height: 158)
                }
                .padding(.horizontal, 20)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Add it to your Home Screen")
                        .font(.headline)
                    Text("1. Long-press an empty spot on the Home Screen\n2. Tap Edit → Add Widget\n3. Search \"World Clock\", pick the medium size")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 28)
            }
            .foregroundStyle(.white)
        }
        .preferredColorScheme(.dark)
        .task {
            temps = await WeatherStore.fetch()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
