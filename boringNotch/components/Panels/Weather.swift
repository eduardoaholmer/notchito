//
//  Weather.swift
//  boringNotch
//
//  The forecast from Open-Meteo, which needs no account. It is told a place rounded to about ten kilometers.
//

import AppKit
import Combine
import CoreLocation
import Defaults
import SwiftUI

struct WeatherPlace: Codable, Equatable, Defaults.Serializable {
    let name: String
    let latitude: Double
    let longitude: Double
}

struct Forecast: Codable, Equatable {
    struct Hour: Codable, Equatable, Identifiable {
        let date: Date, temperature: Double, code: Int, rain: Int, isDay: Bool
        var id: Date { date }
    }
    struct Day: Codable, Equatable, Identifiable {
        let date: Date, code: Int, high: Double, low: Double, rain: Int, sunrise: Date, sunset: Date, uv: Double
        var id: Date { date }
    }

    let readAt: Date
    let temperature: Double, feelsLike: Double, humidity: Int, wind: Double, pressure: Double, code: Int, isDay: Bool
    let hours: [Hour]
    let days: [Day]
    /// The place's own clock, for the hours.
    let timeZone: String

    var sky: Sky { Sky(code: code) }
    var today: Day? { days.first }

    func nextHours(_ count: Int, from now: Date = .now) -> [Hour] {
        Array(hours.drop { $0.date.addingTimeInterval(3600) <= now }.prefix(count))
    }
}

/// The weather codes of the World Meteorological Organization, as far as a drawing tells them apart.
enum Sky: Equatable {
    case clear, partlyCloudy, cloudy, fog, drizzle, rain, snow, storm

    init(code: Int) {
        switch code {
        case 0, 1: self = .clear
        case 2: self = .partlyCloudy
        case 3: self = .cloudy
        case 45, 48: self = .fog
        case 51...57: self = .drizzle
        case 61...67, 80...82: self = .rain
        case 71...77, 85, 86: self = .snow
        case 95...99: self = .storm
        default: self = .cloudy
        }
    }

    var title: String {
        switch self {
        case .clear: return String(localized: "Clear sky")
        case .partlyCloudy: return String(localized: "Partly cloudy")
        case .cloudy: return String(localized: "Cloudy")
        case .fog: return String(localized: "Fog")
        case .drizzle: return String(localized: "Drizzle")
        case .rain: return String(localized: "Rain")
        case .snow: return String(localized: "Snow")
        case .storm: return String(localized: "Storm")
        }
    }

    func symbol(isDay: Bool) -> String {
        switch self {
        case .clear: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case .partlyCloudy: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .rain: return "cloud.rain.fill"
        case .snow: return "cloud.snow.fill"
        case .storm: return "cloud.bolt.rain.fill"
        }
    }

    var clouds: Int { switch self { case .clear: 0; case .partlyCloudy: 4; case .fog: 7; default: 9 } }
}

@MainActor
final class WeatherStore: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WeatherStore()

    enum Problem: Equatable { case offline, noLocation, notFound }

    @Published private(set) var forecast: Forecast?
    @Published private(set) var placeName = ""
    @Published private(set) var isLoading = false
    @Published private(set) var problem: Problem?
    @Published private(set) var suggestions: [WeatherPlace] = []

    private let locator = CLLocationManager()
    private var timer: AnyCancellable?
    private var loading: Task<Void, Never>?
    private var searching: Task<Void, Never>?

    var isSetUp: Bool { Defaults[.weatherUsesLocation] || Defaults[.weatherPlace] != nil }

    private override init() {
        super.init()
        locator.delegate = self
        locator.desiredAccuracy = kCLLocationAccuracyReduced
        struct Saved: Codable { let forecast: Forecast; let name: String }
        if isSetUp, let saved = PanelFile.read(Saved.self, from: "forecast"), saved.forecast.readAt.timeIntervalSinceNow > -6 * 3600 {
            forecast = saved.forecast
            placeName = saved.name
        }
        timer = Timer.publish(every: 1800, tolerance: 300, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            Task { @MainActor in self?.refreshIfOld() }
        }
    }

    // MARK: - Place

    func useLocation() {
        Defaults[.weatherUsesLocation] = true
        Defaults[.weatherPlace] = nil
        problem = nil
        locate()
    }

    func use(_ place: WeatherPlace) {
        Defaults[.weatherPlace] = place
        Defaults[.weatherUsesLocation] = false
        suggestions = []
        load(latitude: place.latitude, longitude: place.longitude, name: place.name)
    }

    func forgetPlace() {
        loading?.cancel()
        Defaults[.weatherPlace] = nil
        Defaults[.weatherUsesLocation] = false
        forecast = nil
        problem = nil
    }

    func search(_ text: String) {
        searching?.cancel()
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count > 1 else { suggestions = []; return }
        searching = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            var parts = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
            parts.queryItems = [.init(name: "name", value: text), .init(name: "count", value: "5"),
                                .init(name: "language", value: Locale.current.language.languageCode?.identifier ?? "en")]
            struct Answer: Decodable {
                struct Place: Decodable { let name: String, latitude: Double, longitude: Double, admin1: String?, country: String? }
                let results: [Place]?
            }
            guard let url = parts.url, let (data, _) = try? await URLSession.shared.data(from: url), !Task.isCancelled,
                  let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return }
            suggestions = (answer.results ?? []).map { place in
                WeatherPlace(name: [place.name, place.admin1, place.country].compactMap { $0 }.joined(separator: ", "),
                             latitude: place.latitude, longitude: place.longitude)
            }
        }
    }

    private func locate() {
        switch locator.authorizationStatus {
        case .notDetermined: locator.requestWhenInUseAuthorization()
        case .denied, .restricted: problem = .noLocation
        default: isLoading = true; locator.requestLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            guard Defaults[.weatherUsesLocation], manager.authorizationStatus != .notDetermined else { return }
            self.refreshIfOld()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in
            guard Defaults[.weatherUsesLocation] else { return }
            // Apple's own service names the city; Open-Meteo only gets the rounded point.
            let place = try? await CLGeocoder().reverseGeocodeLocation(location).first
            self.load(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                      name: place?.locality ?? place?.administrativeArea ?? "")
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.isLoading = false
            if self.forecast == nil { self.problem = .noLocation }
        }
    }

    // MARK: - Forecast

    func refreshIfOld() {
        guard isSetUp, !isLoading, forecast.map({ $0.readAt.timeIntervalSinceNow < -1500 }) ?? true else { return }
        refresh()
    }

    func refresh() {
        problem = nil
        if let place = Defaults[.weatherPlace] {
            load(latitude: place.latitude, longitude: place.longitude, name: place.name)
        } else if Defaults[.weatherUsesLocation] {
            locate()
        }
    }

    private func load(latitude: Double, longitude: Double, name: String) {
        loading?.cancel()
        isLoading = true
        loading = Task {
            defer { if !Task.isCancelled { isLoading = false } }
            do {
                let (data, response) = try await URLSession.shared.data(from: Self.address(latitude: latitude, longitude: longitude))
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let forecast = try Self.read(data)
                guard !Task.isCancelled else { return }
                withAnimation(.smooth) {
                    self.forecast = forecast
                    placeName = name.components(separatedBy: ",").first ?? name
                }
                problem = nil
                struct Saved: Codable { let forecast: Forecast; let name: String }
                PanelFile.write(Saved(forecast: forecast, name: placeName), to: "forecast")
            } catch {
                if !Task.isCancelled, forecast == nil { problem = .offline }
            }
        }
    }

    static func address(latitude: Double, longitude: Double) -> URL {
        var parts = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        parts.queryItems = [
            .init(name: "latitude", value: String(format: "%.1f", latitude)), .init(name: "longitude", value: String(format: "%.1f", longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,relative_humidity_2m,wind_speed_10m,surface_pressure,weather_code,is_day"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,uv_index_max"),
            .init(name: "timezone", value: "auto"), .init(name: "timeformat", value: "unixtime"), .init(name: "forecast_days", value: "7")
        ]
        return parts.url!
    }

    static func read(_ data: Data, now: Date = .now) throws -> Forecast {
        struct Answer: Decodable {
            struct Current: Decodable {
                let temperature_2m, apparent_temperature, relative_humidity_2m, wind_speed_10m, surface_pressure: Double
                let weather_code, is_day: Int
            }
            struct Hourly: Decodable { let time: [Double]; let temperature_2m: [Double?]; let weather_code, precipitation_probability, is_day: [Int?] }
            struct Daily: Decodable {
                let time, sunrise, sunset: [Double]
                let weather_code, precipitation_probability_max: [Int?]
                let temperature_2m_max, temperature_2m_min, uv_index_max: [Double?]
            }
            let timezone: String, current: Current, hourly: Hourly, daily: Daily
        }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        func at<Value>(_ list: [Value?], _ index: Int) -> Value? { list.indices.contains(index) ? list[index] : nil }
        let hourly = answer.hourly, daily = answer.daily
        let hours = hourly.time.indices.compactMap { index -> Forecast.Hour? in
            guard let temperature = at(hourly.temperature_2m, index) else { return nil }
            return .init(date: Date(timeIntervalSince1970: hourly.time[index]), temperature: temperature,
                         code: at(hourly.weather_code, index) ?? 3, rain: at(hourly.precipitation_probability, index) ?? 0,
                         isDay: at(hourly.is_day, index) != 0)
        }
        let days = daily.time.indices.compactMap { index -> Forecast.Day? in
            guard let high = at(daily.temperature_2m_max, index), let low = at(daily.temperature_2m_min, index),
                  daily.sunrise.indices.contains(index), daily.sunset.indices.contains(index) else { return nil }
            return .init(date: Date(timeIntervalSince1970: daily.time[index]), code: at(daily.weather_code, index) ?? 3, high: high, low: low,
                         rain: at(daily.precipitation_probability_max, index) ?? 0, sunrise: Date(timeIntervalSince1970: daily.sunrise[index]),
                         sunset: Date(timeIntervalSince1970: daily.sunset[index]), uv: at(daily.uv_index_max, index) ?? 0)
        }
        let current = answer.current
        return Forecast(readAt: now, temperature: current.temperature_2m, feelsLike: current.apparent_temperature,
                        humidity: Int(current.relative_humidity_2m), wind: current.wind_speed_10m, pressure: current.surface_pressure,
                        code: current.weather_code, isDay: current.is_day == 1, hours: hours, days: days, timeZone: answer.timezone)
    }

    /// In the unit the person chose; the forecast is kept in Celsius.
    static func degrees(_ celsius: Double) -> String {
        let value = Defaults[.weatherFahrenheit] ? celsius * 9 / 5 + 32 : celsius
        return "\(Int(value.rounded()))°"
    }

    #if DEBUG
    func showSample(_ forecast: Forecast, name: String) { self.forecast = forecast; placeName = name }
    #endif
}

// MARK: - The sky

/// The hour of the day as colors, with what is falling from it. It only moves while someone is looking.
struct SkyView: View {
    let sky: Sky
    let isDay: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var colors: [Color] {
        let dull: Bool = switch sky { case .clear, .partlyCloudy: false; default: true }
        switch (isDay, dull) {
        case (true, false): return [Color(red: 0.13, green: 0.36, blue: 0.72), Color(red: 0.35, green: 0.6, blue: 0.9)]
        case (true, true): return [Color(red: 0.22, green: 0.29, blue: 0.38), Color(red: 0.42, green: 0.49, blue: 0.58)]
        case (false, false): return [Color(red: 0.03, green: 0.05, blue: 0.16), Color(red: 0.11, green: 0.16, blue: 0.36)]
        case (false, true): return [Color(red: 0.06, green: 0.08, blue: 0.13), Color(red: 0.17, green: 0.2, blue: 0.28)]
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            Canvas { graphics, size in draw(in: &graphics, size: size, time: time) }
        }
        .background(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
        .accessibilityHidden(true)
    }

    /// The same number for the same index, so nothing jumps between frames.
    private func chance(_ index: Int, _ salt: Int) -> Double {
        let value = sin(Double(index * 127 + salt * 311)) * 43_758.5453
        return value - value.rounded(.down)
    }

    private func draw(in graphics: inout GraphicsContext, size: CGSize, time: Double) {
        if !isDay, sky == .clear || sky == .partlyCloudy {
            for index in 0..<46 {
                let point = CGPoint(x: chance(index, 1) * size.width, y: chance(index, 2) * size.height * 0.85)
                let glow = 0.35 + 0.35 * sin(time * (0.6 + chance(index, 3)) + chance(index, 4) * 6)
                let radius = 0.5 + chance(index, 5) * 0.8
                graphics.fill(Path(ellipseIn: CGRect(x: point.x, y: point.y, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(glow)))
            }
        }
        if sky == .clear || sky == .partlyCloudy {
            let center = CGPoint(x: size.width * 0.63, y: size.height * 0.2), breath = 1 + 0.03 * sin(time * 0.5)
            let reach = size.height * (isDay ? 0.95 : 0.5) * breath
            graphics.fill(Path(ellipseIn: CGRect(x: center.x - reach, y: center.y - reach, width: reach * 2, height: reach * 2)),
                          with: .radialGradient(Gradient(colors: [(isDay ? Color(red: 1, green: 0.93, blue: 0.7) : .white).opacity(isDay ? 0.6 : 0.22), .clear]),
                                                center: center, startRadius: 0, endRadius: reach))
        }
        for index in 0..<sky.clouds { drawCloud(index, in: &graphics, size: size, time: time) }
        switch sky {
        case .drizzle: drawRain(60, in: &graphics, size: size, time: time)
        case .rain: drawRain(120, in: &graphics, size: size, time: time)
        case .storm:
            drawRain(150, in: &graphics, size: size, time: time)
            // A flash now and then, never a quick series of them.
            let beat = time.truncatingRemainder(dividingBy: 9)
            if beat < 0.35 { graphics.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.22 * (1 - beat / 0.35)))) }
        case .snow:
            for index in 0..<70 {
                let fall = (chance(index, 1) + time * (0.05 + chance(index, 2) * 0.05)).truncatingRemainder(dividingBy: 1)
                let x = chance(index, 3) * size.width + sin(time * 0.7 + Double(index)) * 9, radius = 1 + chance(index, 4) * 1.6
                graphics.fill(Path(ellipseIn: CGRect(x: x, y: fall * (size.height + 10) - 5, width: radius * 2, height: radius * 2)), with: .color(.white.opacity(0.75)))
            }
        default: break
        }
    }

    private func drawCloud(_ index: Int, in graphics: inout GraphicsContext, size: CGSize, time: Double) {
        let width = size.width * (0.3 + chance(index, 1) * 0.28), height = width * 0.3
        let span = size.width + width * 2
        let x = (chance(index, 2) * span + time * (2.5 + chance(index, 3) * 4)).truncatingRemainder(dividingBy: span) - width
        let y = size.height * (sky == .fog ? chance(index, 4) * 0.9 : chance(index, 4) * 0.42) - height * 0.3
        var cloud = graphics
        cloud.addFilter(.blur(radius: height * 0.22))
        cloud.opacity = isDay ? 0.34 : 0.13
        for puff in 0..<5 {
            let side = height * (0.7 + chance(index * 7 + puff, 5) * 0.7)
            cloud.fill(Path(ellipseIn: CGRect(x: x + width * Double(puff) / 5.5, y: y + height * 0.5 - side / 2 + chance(index * 5 + puff, 6) * height * 0.3,
                                              width: side * 1.7, height: side)), with: .color(.white))
        }
    }

    private func drawRain(_ count: Int, in graphics: inout GraphicsContext, size: CGSize, time: Double) {
        var path = Path()
        for index in 0..<count {
            let fall = (chance(index, 1) + time * (1.1 + chance(index, 2) * 0.7)).truncatingRemainder(dividingBy: 1)
            let start = CGPoint(x: chance(index, 3) * (size.width + 30) - fall * 14, y: fall * (size.height + 30) - 15)
            path.move(to: start)
            path.addLine(to: CGPoint(x: start.x - 1.6, y: start.y + 9 + chance(index, 4) * 6))
        }
        graphics.stroke(path, with: .color(.white.opacity(0.28)), lineWidth: 0.9)
    }
}

struct SkySymbol: View {
    let sky: Sky
    let isDay: Bool

    var body: some View {
        let image = Image(systemName: sky.symbol(isDay: isDay)), sun = Color(red: 1, green: 0.82, blue: 0.2), water = Color(red: 0.5, green: 0.82, blue: 1)
        switch sky {
        case .clear: image.symbolRenderingMode(.monochrome).foregroundStyle(isDay ? sun : .white)
        case .partlyCloudy: image.symbolRenderingMode(.palette).foregroundStyle(.white, isDay ? sun : .white.opacity(0.8))
        case .drizzle, .rain, .snow: image.symbolRenderingMode(.palette).foregroundStyle(.white, water)
        case .storm: image.symbolRenderingMode(.palette).foregroundStyle(.white, sun, water)
        case .cloudy, .fog: image.symbolRenderingMode(.monochrome).foregroundStyle(.white)
        }
    }
}

// MARK: - The page

struct WeatherPage: View {
    @ObservedObject private var store = WeatherStore.shared
    @Default(.compactPages) private var compactPages
    @Default(.weatherFahrenheit) private var fahrenheit

    var body: some View {
        Group {
            if !store.isSetUp {
                WeatherSetup()
            } else if let forecast = store.forecast {
                content(forecast, isCompact: compactPages.contains(NotchViews.weather.rawValue))
            } else if let problem = store.problem {
                PanelMessage(symbol: problem == .noLocation ? "location.slash" : "wifi.slash",
                             title: problem == .noLocation ? "The Mac did not say where it is" : "Could not reach the forecast",
                             tint: PanelColor.water, action: ("Choose a city", store.forgetPlace))
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear(perform: store.refreshIfOld)
    }

    private func content(_ forecast: Forecast, isCompact: Bool) -> some View {
        VStack(alignment: .leading, spacing: isCompact ? 8 : 12) {
            HStack(alignment: .top, spacing: 14) {
                SkySymbol(sky: forecast.sky, isDay: forecast.isDay)
                    .font(.system(size: isCompact ? 36 : 46))
                    .frame(width: isCompact ? 50 : 62, height: isCompact ? 46 : 60)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: WeatherStore.degrees(forecast.temperature)).font(.reading(isCompact ? 32 : 42, .bold))
                    Text(verbatim: forecast.sky.title).font(.panel(12.5, .semibold))
                    if let today = forecast.today {
                        Text("High \(WeatherStore.degrees(today.high)) · Low \(WeatherStore.degrees(today.low))").font(.panel(11)).opacity(0.75)
                    }
                }
                Spacer()
                details(forecast, isCompact: isCompact)
            }
            HStack(spacing: 0) { ForEach(forecast.nextHours(isCompact ? 12 : 13)) { hour($0, in: forecast) } }
                .padding(.vertical, isCompact ? 2 : 8)
                .background(.black.opacity(isCompact ? 0 : 0.16), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if !isCompact { week(forecast) }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func details(_ forecast: Forecast, isCompact: Bool) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
            GridRow {
                detail("thermometer.medium", "Feels like", WeatherStore.degrees(forecast.feelsLike))
                if !isCompact { detail("sun.max", "UV", String(format: "%.0f", forecast.today?.uv ?? 0)) }
            }
            GridRow {
                detail("wind", "Wind", "\(Int(forecast.wind.rounded())) km/h")
                if !isCompact { detail("gauge.medium", "Pressure", "\(Int(forecast.pressure.rounded())) hPa") }
            }
            GridRow {
                detail("humidity", "Humidity", "\(forecast.humidity)%")
                if !isCompact, let today = forecast.today {
                    let isUp = Date.now < today.sunrise || Date.now > today.sunset
                    detail(isUp ? "sunrise" : "sunset", isUp ? "Sunrise" : "Sunset", hour(isUp ? nextSunrise(forecast) : today.sunset, in: forecast))
                }
            }
        }
    }

    private func nextSunrise(_ forecast: Forecast) -> Date { forecast.days.map(\.sunrise).first { $0 > .now } ?? forecast.today?.sunrise ?? .now }

    private func detail(_ symbol: String, _ title: LocalizedStringKey, _ value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).frame(width: 15).opacity(0.8)
            Text(title).opacity(0.75)
            Text(verbatim: value).font(.reading(11.5))
        }
        .font(.panel(11, .medium))
        .fixedSize()
    }

    private func hour(_ date: Date, in forecast: Forecast) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(identifier: forecast.timeZone) ?? .current
        return date.formatted(style)
    }

    private func hour(_ hour: Forecast.Hour, in forecast: Forecast) -> some View {
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(identifier: forecast.timeZone) ?? .current
        let isNow = hour.id == forecast.nextHours(1).first?.id
        return VStack(spacing: 4) {
            if isNow { Text("now").font(.panel(10, .bold)) } else { Text(verbatim: "\(calendar.component(.hour, from: hour.date))").font(.reading(10, .medium)).opacity(0.75) }
            SkySymbol(sky: Sky(code: hour.code), isDay: hour.isDay).font(.system(size: 14)).frame(height: 18)
            Text(verbatim: WeatherStore.degrees(hour.temperature)).font(.reading(11.5))
            Text(verbatim: hour.rain >= 10 ? "\(hour.rain)%" : " ").font(.reading(8.5)).foregroundStyle(Color(red: 0.7, green: 0.9, blue: 1))
        }
        .frame(maxWidth: .infinity)
    }

    private func week(_ forecast: Forecast) -> some View {
        let low = forecast.days.map(\.low).min() ?? 0, high = forecast.days.map(\.high).max() ?? 1
        return HStack(spacing: 6) {
            ForEach(forecast.days) { day in
                HStack(spacing: 7) {
                    VStack(spacing: 3) {
                        Text(day.date, format: .dateTime.weekday(.abbreviated)).font(.panel(9.5, .semibold)).textCase(.uppercase).opacity(0.8)
                        SkySymbol(sky: Sky(code: day.code), isDay: true).font(.system(size: 14)).frame(height: 17)
                    }
                    // The week's coldest and warmest are the ends of every bar.
                    GeometryReader { geometry in
                        let height = geometry.size.height, span = max(1, high - low)
                        Capsule().fill(.white.opacity(0.18)).overlay(alignment: .top) {
                            Capsule().fill(LinearGradient(colors: [PanelColor.focus, PanelColor.water], startPoint: .top, endPoint: .bottom))
                                .frame(height: max(5, height * (day.high - day.low) / span)).offset(y: height * (high - day.high) / span)
                        }
                    }
                    .frame(width: 4)
                    VStack(spacing: 4) {
                        Text(verbatim: WeatherStore.degrees(day.high))
                        Text(verbatim: WeatherStore.degrees(day.low)).opacity(0.65)
                    }
                    .font(.reading(11))
                }
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
                .background(.black.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(height: 56)
    }
}

private struct WeatherSetup: View {
    @ObservedObject private var store = WeatherStore.shared
    @State private var city = ""

    var body: some View {
        VStack(spacing: 10) {
            PanelMessage(symbol: "cloud.sun.fill", title: "Weather for where you are",
                         detail: "The forecast comes from Open-Meteo, which only gets an approximate place, never your address.",
                         tint: PanelColor.water, action: ("Use my location", store.useLocation))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                TextField("Or type a city", text: $city).textFieldStyle(.plain).onChange(of: city) { store.search(city) }
                    .onSubmit { if let first = store.suggestions.first { store.use(first) } }
            }
            .font(.panel(12))
            .padding(.horizontal, 11)
            .frame(width: 300, height: 28)
            .background(.white.opacity(0.09), in: .capsule)
            VStack(spacing: 1) {
                ForEach(store.suggestions, id: \.name) { place in
                    Button { store.use(place) } label: {
                        Text(verbatim: place.name).font(.panel(11.5, .medium)).lineLimit(1).frame(width: 290, height: 21, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(IslandPressStyle())
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}
