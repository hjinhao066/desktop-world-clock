import ServiceManagement
import SwiftUI

final class SettingsViewModel: ObservableObject {
    @Published var query = ""
    @Published var launchAtLogin = SettingsView.currentLoginStatus()
    @Published var loginStatusNote: String? = nil
}

struct SettingsView: View {
    @ObservedObject var store: CityStore
    @ObservedObject var weather: Weather
    @StateObject private var searcher: CitySearcher
    @StateObject private var vm = SettingsViewModel()

    var onResetPosition: () -> Void
    var onClose: () -> Void

    init(store: CityStore, weather: Weather, onResetPosition: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.store = store
        self.weather = weather
        _searcher = StateObject(wrappedValue: CitySearcher(catalog: store.catalog))
        self.onResetPosition = onResetPosition
        self.onClose = onClose
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                selectedCitiesPane
                    .frame(width: 240)
                Divider()
                searchCitiesPane
                    .frame(minWidth: 300, maxWidth: .infinity)
            }
            Divider()
            preferencesBar
        }
        .frame(minWidth: 560, minHeight: 460)
        .onExitCommand { onClose() }
    }

    private var selectedCitiesPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Selected Cities (\(store.settings.cities.count))")
                    .font(.headline)
                Spacer()
                Button {
                    store.resetToDefaultCities()
                    weather.updateCities(store.settings.cities)
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Reset to default 5 cities")
                .accessibilityLabel("Reset to default 5 cities")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            List {
                ForEach(Array(store.settings.cities.enumerated()), id: \.element.id) { index, city in
                    let r = read(city, at: Date(), use12Hour: store.settings.use12Hour)
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(city.name)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Text("\(r.time)\(r.ampm.map { " \($0)" } ?? "") · \(city.country)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        HStack(spacing: 2) {
                            Button {
                                store.moveCity(id: city.id, delta: -1)
                            } label: {
                                Image(systemName: "chevron.up")
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == 0)
                            .help("Move up")
                            .accessibilityLabel("Move \(city.name) up")

                            Button {
                                store.moveCity(id: city.id, delta: 1)
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .disabled(index == store.settings.cities.count - 1)
                            .help("Move down")
                            .accessibilityLabel("Move \(city.name) down")

                            Button {
                                store.removeCity(id: city.id)
                                weather.updateCities(store.settings.cities)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundStyle(store.settings.cities.count > 1 ? .red : .secondary)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .disabled(store.settings.cities.count <= 1)
                            .help(store.settings.cities.count <= 1 ? "At least 1 city is required" : "Remove \(city.name)")
                            .accessibilityLabel("Remove \(city.name)")
                        }
                    }
                    .padding(.vertical, 2)
                }
                .onMove { src, dst in
                    store.moveCities(fromOffsets: src, toOffset: dst)
                }
            }
            .listStyle(.inset)
        }
    }

    private var searchCitiesPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search any city worldwide...", text: $vm.query)
                    .textFieldStyle(.plain)
                    .onChange(of: vm.query) { _, newValue in
                        searcher.search(newValue)
                    }
                if searcher.isSearching {
                    ProgressView()
                        .controlSize(.small)
                } else if !vm.query.isEmpty {
                    Button {
                        vm.query = ""
                        searcher.search("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .help("Clear search")
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            if let note = searcher.onlineOfflineNote {
                HStack(spacing: 6) {
                    Image(systemName: "wifi.slash")
                        .font(.caption)
                    Text(note)
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                Divider()
            }

            if searcher.results.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "globe")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text(searcher.isSearching ? "Searching..." : "No matching cities")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                List(searcher.results) { city in
                    let alreadyAdded = store.settings.cities.contains { store.isDuplicate($0, city) }
                    let r = read(city, at: Date(), use12Hour: store.settings.use12Hour)
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(city.name)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Text(city.country.isEmpty ? city.tzId : "\(city.country) · \(city.tzId)")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text("\(r.time)\(r.ampm.map { " \($0)" } ?? "")")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button {
                            store.addCity(city)
                            weather.updateCities(store.settings.cities)
                        } label: {
                            Image(systemName: alreadyAdded ? "checkmark.circle.fill" : "plus.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(alreadyAdded ? Color.secondary : Color.accentColor)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(alreadyAdded)
                        .help(alreadyAdded ? "Already added" : "Add \(city.name)")
                        .accessibilityLabel(alreadyAdded ? "\(city.name) already added" : "Add \(city.name)")
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset)
            }
        }
    }

    private var preferencesBar: some View {
        VStack(spacing: 6) {
            HStack(spacing: 16) {
                Toggle("12-Hour Clock", isOn: Binding(
                    get: { store.settings.use12Hour },
                    set: {
                        store.settings.use12Hour = $0
                        store.save()
                    }
                ))
                Toggle("Pin to Desktop", isOn: Binding(
                    get: { store.settings.pinToDesktop },
                    set: {
                        store.settings.pinToDesktop = $0
                        store.save()
                    }
                ))
                Toggle("Launch at Login", isOn: Binding(
                    get: { vm.launchAtLogin },
                    set: { toggleLaunchAtLogin($0) }
                ))
                Spacer()
                Button {
                    weather.refresh(cities: store.settings.cities)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Refresh weather now")
                .accessibilityLabel("Refresh weather")

                Button("Reset Position", action: onResetPosition)
                    .buttonStyle(.bordered)
                Button("Done", action: onClose)
                    .buttonStyle(.borderedProminent)
            }
            if let note = vm.loginStatusNote ?? weatherStatusText {
                HStack {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(weather.lastError != nil ? .orange : .secondary)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var weatherStatusText: String? {
        if weather.isLoading { return "Updating weather..." }
        if let err = weather.lastError { return "Weather update failed: \(err)" }
        if let updated = weather.lastUpdated {
            let f = DateFormatter()
            f.timeStyle = .short
            f.dateStyle = .none
            return "Weather updated at \(f.string(from: updated))"
        }
        return nil
    }

    static func currentLoginStatus() -> Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    private func toggleLaunchAtLogin(_ enable: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enable {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
                vm.launchAtLogin = SMAppService.mainApp.status == .enabled
                vm.loginStatusNote = nil
            } catch {
                vm.launchAtLogin = SMAppService.mainApp.status == .enabled
                vm.loginStatusNote = "Login item requires WorldClock in Applications."
            }
        }
    }
}
