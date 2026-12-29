//
//  PanelsSettings.swift
//  boringNotch
//

import AppKit
import Defaults
import LaunchAtLogin
import SwiftUI

struct PanelsSettings: View {
    @Default(.islandGlass) private var glass
    @Default(.moduleBar) private var moduleBar
    @Default(.startPage) private var startPage
    @Default(.weatherFahrenheit) private var fahrenheit
    @Default(.wellbeing) private var wellbeing
    @Default(.wellbeingGoals) private var goals
    @Default(.screenTime) private var screenTime
    @Default(.screenTimeExcluded) private var excluded
    @State private var isErasing = false

    var body: some View {
        Form {
            Section("The open notch") {
                Toggle("Glass at the bottom", isOn: $glass)
                Picker("Opens on", selection: $startPage) {
                    ForEach(NotchViews.available) { Text(verbatim: $0.title).tag($0.rawValue) }
                }
                Toggle("A bar of modules in place of the three round buttons below", isOn: $moduleBar)
                if moduleBar { ModuleChooser() }
            }
            ProfileSettings()
            Section {
                Defaults.Toggle(key: .agendaAlerts) { Text("Warn before events and when tasks are due") }
                Picker("How long before an event", selection: Binding { Defaults[.agendaAlertMinutes] } set: { Defaults[.agendaAlertMinutes] = $0 }) {
                    ForEach([1, 2, 5, 10, 15], id: \.self) { Text(verbatim: "\($0) min").tag($0) }
                }
                Defaults.Toggle(key: .agendaAlertSound) { Text("With a sound") }
                Defaults.Toggle(key: .eventCountdown) { Text("Count down to the next event in the closed notch") }
                HourStepper(title: "The day begins at", key: .dayStartHour, range: 0...12)
                HourStepper(title: "The day ends at", key: .dayEndHour, range: 13...24)
            } header: { Text("Agenda and tasks") } footer: { Text("Only the calendars chosen in the Calendar tab are used.") }
            Section("Weather") {
                Picker("Temperature in", selection: $fahrenheit) { Text(verbatim: "°C").tag(false); Text(verbatim: "°F").tag(true) }
                Defaults.Toggle(key: .closedWeather) { Text("Show it in the closed notch") }
                Defaults.Toggle(key: .rotateActivities) { Text("Take turns with the music and the next event") }
                HStack {
                    Text("Forecast by Open-Meteo, under the CC BY 4.0 license.").foregroundStyle(.secondary)
                    Spacer()
                    Link(destination: URL(string: "https://open-meteo.com")!) { Text(verbatim: "open-meteo.com") }
                }
                .font(.caption)
            }
            Section("Screen time") {
                Toggle("Count how long each app is in front", isOn: $screenTime)
                ForEach(excluded, id: \.self) { app in
                    HStack {
                        Text("\(ScreenTimeStore.shared.name(of: app)) is not counted")
                        Spacer()
                        Button("Count again") { excluded.removeAll { $0 == app } }
                    }
                }
                Button("Erase what was counted…", role: .destructive) { isErasing = true }
                    .confirmationDialog("Erase the screen time of every day?", isPresented: $isErasing) { Button("Erase", role: .destructive) { ScreenTimeStore.shared.erase() } }
            }
            Section("Wellbeing") {
                Toggle("Follow breaks, water and breathing", isOn: $wellbeing)
                Picker("Remind me to get up after", selection: Binding { Defaults[.breakReminderMinutes] } set: { Defaults[.breakReminderMinutes] = $0 }) {
                    Text("Never").tag(0)
                    ForEach([30, 45, 60, 90, 120], id: \.self) { Text(verbatim: PanelTime.short(Double($0) * 60)).tag($0) }
                }
                Stepper("Breaks a day: \(goals.breaks)", value: $goals.breaks, in: 1...16)
                Stepper("Water a day: \(goals.water) ml", value: $goals.water, in: 500...5000, step: 250)
                Stepper("Breathing a day: \(goals.mindfulMinutes) min", value: $goals.mindfulMinutes, in: 1...30)
            }
            if wellbeing || PhoneHealth.shared.isPaired { PhoneHealthSettings() }
            TranslationSettings()
            CodeSettingsSection()
            Section {
                Defaults.Toggle(key: .windowSnap) { Text("Offer places to a window dragged to the notch") }
                Defaults.Toggle(key: .lockScreenPlayer) { Text("Song and buttons on the lock screen") }
            } header: { Text("More") } footer: { Text("Moving windows needs the Accessibility permission. The lock screen uses a part of macOS that Apple does not document, so an update may break it.") }
        }
        .navigationTitle("Panels")
    }
}

private struct HourStepper: View {
    let title: LocalizedStringKey
    let key: Defaults.Key<Int>
    let range: ClosedRange<Int>
    @State private var hour = 0

    var body: some View {
        Stepper(value: Binding { hour } set: { hour = $0; Defaults[key] = $0 }, in: range) {
            HStack { Text(title); Spacer(); Text(verbatim: "\(hour) h").foregroundStyle(.secondary) }
        }
        .onAppear { hour = Defaults[key] }
    }
}

private struct ModuleChooser: View {
    @Default(.modules) private var modules

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), alignment: .leading, spacing: 6) {
            ForEach(NotchViews.available) { page in
                Toggle(isOn: Binding { modules.contains(page.rawValue) } set: { isOn in
                    if isOn { modules.append(page.rawValue) } else { modules.removeAll { $0 == page.rawValue } }
                }) { Label { Text(verbatim: page.title).lineLimit(1) } icon: { Image(systemName: page.symbol) } }
                    .toggleStyle(.checkbox)
                    .disabled(modules.count >= 10 && !modules.contains(page.rawValue))
            }
        }
        .font(.callout)
    }
}

private struct ProfileSettings: View {
    @Default(.dashboardProfiles) private var profiles
    private static let symbols = ["house.fill", "briefcase.fill", "leaf.fill", "book.fill", "gamecontroller.fill", "moon.fill", "airplane", "paintbrush.fill", "dumbbell.fill"]

    var body: some View {
        Section {
            ForEach($profiles) { $profile in
                DisclosureGroup {
                    TextField("Name", text: $profile.name)
                    Picker("Symbol", selection: $profile.symbol) { ForEach(Self.symbols, id: \.self) { Image(systemName: $0).tag($0) } }
                    Toggle("Turn on by the hour", isOn: Binding { profile.hours != nil } set: { profile.hours = $0 ? .init() : nil })
                    if let hours = profile.hours {
                        DatePicker("From", selection: time(hours.from) { profile.hours?.from = $0 }, displayedComponents: .hourAndMinute)
                        DatePicker("To", selection: time(hours.to) { profile.hours?.to = $0 }, displayedComponents: .hourAndMinute)
                        HStack(spacing: 4) {
                            ForEach(1...7, id: \.self) { day in
                                let isOn = hours.weekdays.contains(day)
                                Button { if isOn { profile.hours?.weekdays.remove(day) } else { profile.hours?.weekdays.insert(day) } } label: {
                                    Text(verbatim: Calendar.current.veryShortWeekdaySymbols[day - 1]).frame(width: 24, height: 24)
                                        .background(isOn ? Color.accentColor : Color.secondary.opacity(0.2), in: .circle).foregroundStyle(isOn ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(verbatim: Calendar.current.weekdaySymbols[day - 1]))
                                .accessibilityAddTraits(isOn ? .isSelected : [])
                            }
                        }
                    }
                    if profiles.count > 1 { Button("Delete the profile", role: .destructive) { profiles.removeAll { $0.id == profile.id } } }
                } label: { Label { Text(verbatim: profile.name) } icon: { Image(systemName: profile.symbol) } }
            }
            if profiles.count < 6 {
                Button("New profile") { profiles.append(.init(name: String(localized: "New profile"), symbol: "book.fill", widgets: [.clock, .weather, .music])) }
            }
        } header: { Text("Profiles of the Start page") } footer: {
            Text("To change with a Focus, open Focus in System Settings, choose one, and add the Notchito filter. What each profile shows is chosen in the Start page itself.")
        }
    }

    private func time(_ minutes: Int, set: @escaping (Int) -> Void) -> Binding<Date> {
        let day = Calendar.current.startOfDay(for: .now)
        return Binding { Calendar.current.date(byAdding: .minute, value: minutes, to: day) ?? day } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            set((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        }
    }
}

private struct TranslationSettings: View {
    @Default(.translationEngine) private var engine
    @Default(.translationServer) private var server
    @Default(.translationModel) private var model

    var body: some View {
        Section {
            Picker("Translate with", selection: $engine) {
                Text("Apple, on this Mac").tag(TranslationEngine.apple)
                Text("A server of mine").tag(TranslationEngine.server)
            }
            if engine == .server {
                HStack {
                    Button("Ollama") { server = "http://localhost:11434/v1" }
                    Button("OpenAI") { server = "https://api.openai.com/v1" }
                }
                TextField("Address", text: $server)
                TextField("Model", text: $model)
                SecretField(title: "Key", name: .translation)
            }
        } header: { Text("Translation") } footer: {
            if engine == .server { Text("The text you translate is sent to this address. The key is kept in the keychain.") }
        }
    }
}

/// Shows whether there is a key, never the key.
struct SecretField: View {
    let title: LocalizedStringKey
    let name: Secrets.Name
    var changed: () -> Void = {}
    @State private var text = ""
    @State private var isSaved = false

    var body: some View {
        HStack {
            SecureField(title, text: $text, prompt: Text(isSaved ? "Saved in the keychain" : "Paste it here")).onSubmit(save)
            if !text.isEmpty { Button("Save", action: save) } else if isSaved { Button("Remove") { Secrets.save("", as: name); isSaved = false; changed() } }
        }
        .onAppear { isSaved = Secrets.read(name) != nil }
    }

    private func save() {
        guard !text.isEmpty else { return }
        isSaved = Secrets.save(text, as: name)
        if isSaved { text = "" } else { NSSound.beep() }
        changed()
    }
}

private struct CodeSettingsSection: View {
    @Default(.codeSettings) private var settings

    var body: some View {
        Section {
            DisclosureGroup("GitHub") {
                SecretField(title: "Token", name: .github, changed: CodeStore.shared.refresh)
                TextField("Builds of", text: $settings.githubRepositories, prompt: Text("owner/repository, one per line"), axis: .vertical).lineLimit(1...5)
            }
            DisclosureGroup("GitLab") {
                SecretField(title: "Token", name: .gitlab, changed: CodeStore.shared.refresh)
                TextField("Address", text: $settings.gitlabAddress)
                TextField("Builds of", text: $settings.gitlabProjects, prompt: Text("group/project, one per line"), axis: .vertical).lineLimit(1...5)
            }
            DisclosureGroup("Bitbucket") {
                TextField("Account e-mail", text: $settings.bitbucketAccount)
                SecretField(title: "Token", name: .bitbucket, changed: CodeStore.shared.refresh)
                TextField("Repositories", text: $settings.bitbucketRepositories, prompt: Text("workspace/repository, one per line"), axis: .vertical).lineLimit(1...5)
            }
            DisclosureGroup("Jira") {
                TextField("Address", text: $settings.jiraAddress, prompt: Text(verbatim: "https://empresa.atlassian.net"))
                TextField("Account e-mail", text: $settings.jiraAccount)
                SecretField(title: "Token", name: .jira, changed: CodeStore.shared.refresh)
                TextField("Search", text: $settings.jiraQuery, axis: .vertical).lineLimit(1...4)
            }
            Toggle("Also list what I opened myself", isOn: $settings.showsMine)
        } header: { Text("Code") } footer: { Text("Each token is kept in the keychain and only sent to its own service. One that can only read is enough, except to move Jira issues.") }
    }
}
