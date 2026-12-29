//
//  PanelDefaults.swift
//  boringNotch
//
//  What the panels remember. Whatever counts, asks or reaches the network starts turned off.
//

import Defaults
import Foundation

extension Defaults.Keys {
    // The island
    static let islandGlass = Key<Bool>("islandGlass", default: true)
    /// The pages shown in their smaller size.
    static let compactPages = Key<Set<String>>("compactPages", default: [])
    static let startPage = Key<String>("startPage", default: NotchViews.home.rawValue)
    static let moduleBar = Key<Bool>("moduleBar", default: false)
    static let modules = Key<[String]>("modules", default: ["dashboard", "home", "calendar", "tasks", "weather", "screenTime", "health", "shelf"])

    // Agenda
    static let dayStartHour = Key<Int>("dayStartHour", default: 7)
    static let dayEndHour = Key<Int>("dayEndHour", default: 22)
    static let agendaAlerts = Key<Bool>("agendaAlerts", default: true)
    static let agendaAlertMinutes = Key<Int>("agendaAlertMinutes", default: 5)
    static let agendaAlertSound = Key<Bool>("agendaAlertSound", default: false)
    static let eventCountdown = Key<Bool>("eventCountdown", default: true)

    // Weather
    static let weatherUsesLocation = Key<Bool>("weatherUsesLocation", default: false)
    static let weatherPlace = Key<WeatherPlace?>("weatherPlace", default: nil)
    static let weatherFahrenheit = Key<Bool>("weatherFahrenheit", default: Locale.current.measurementSystem == .us)
    static let closedWeather = Key<Bool>("closedWeather", default: false)
    static let rotateActivities = Key<Bool>("rotateActivities", default: false)

    // Screen time
    static let screenTime = Key<Bool>("screenTime", default: false)
    static let screenTimeExcluded = Key<[String]>("screenTimeExcluded", default: [])
    static let screenTimeCategories = Key<[String: String]>("screenTimeCategories", default: [:])

    // Wellbeing
    static let wellbeing = Key<Bool>("wellbeing", default: false)
    static let wellbeingGoals = Key<WellbeingGoals>("wellbeingGoals", default: WellbeingGoals())
    /// Zero for no reminder.
    static let breakReminderMinutes = Key<Int>("breakReminderMinutes", default: 60)
    static let breathPattern = Key<BreathPattern>("breathPattern", default: .box)

    // Translation
    static let translationEngine = Key<TranslationEngine>("translationEngine", default: .apple)
    static let translationSource = Key<String>("translationSource", default: "")
    static let translationTarget = Key<String>("translationTarget", default: "pt-BR")
    static let translationServer = Key<String>("translationServer", default: "http://localhost:11434/v1")
    static let translationModel = Key<String>("translationModel", default: "")

    // Code
    static let codeSettings = Key<CodeSettings>("codeSettings", default: CodeSettings())
}
