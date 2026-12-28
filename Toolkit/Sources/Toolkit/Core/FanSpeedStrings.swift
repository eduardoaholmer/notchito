// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// Copyright (C) 2026 Notchito contributors
// Changed in December 2026: only the words for reading the fans.

struct FanSpeedStrings {
    let title: String
    let fanNameFormat: String
    let rpmFormat: String
}

extension FeatureStrings {
    static func fanSpeed(_ language: AppLanguage) -> FanSpeedStrings {
        switch language {
        case .enUS: return FanSpeedStrings(title: "Fan speed", fanNameFormat: "Fan %d", rpmFormat: "%d RPM")
        case .nl: return FanSpeedStrings(title: "Ventilatorsnelheid", fanNameFormat: "Ventilator %d", rpmFormat: "%d RPM")
        case .ptBR: return FanSpeedStrings(title: "Velocidade das ventoinhas", fanNameFormat: "Ventoinha %d", rpmFormat: "%d RPM")
        case .tr: return FanSpeedStrings(title: "Fan hızı", fanNameFormat: "Fan %d", rpmFormat: "%d RPM")
        case .ru: return FanSpeedStrings(title: "Скорость вентилятора", fanNameFormat: "Вентилятор %d", rpmFormat: "%d об/мин")
        case .es: return FanSpeedStrings(title: "Velocidad de ventiladores", fanNameFormat: "Ventilador %d", rpmFormat: "%d RPM")
        case .ca: return FanSpeedStrings(title: "Velocitat dels ventiladors", fanNameFormat: "Ventilador %d", rpmFormat: "%d RPM")
        case .sk: return FanSpeedStrings(title: "Otáčky ventilátora", fanNameFormat: "Ventilátor %d", rpmFormat: "%d ot./min")
        case .cs: return FanSpeedStrings(title: "Otáčky ventilátoru", fanNameFormat: "Ventilátor %d", rpmFormat: "%d ot./min")
        case .de: return FanSpeedStrings(title: "Lüftergeschwindigkeit", fanNameFormat: "Lüfter %d", rpmFormat: "%d U/min")
        case .fr: return FanSpeedStrings(title: "Vitesse des ventilateurs", fanNameFormat: "Ventilateur %d", rpmFormat: "%d tr/min")
        case .it: return FanSpeedStrings(title: "Velocità ventole", fanNameFormat: "Ventola %d", rpmFormat: "%d RPM")
        case .ja: return FanSpeedStrings(title: "ファン速度", fanNameFormat: "ファン%d", rpmFormat: "%d RPM")
        case .ko: return FanSpeedStrings(title: "팬 속도", fanNameFormat: "팬 %d", rpmFormat: "%d RPM")
        case .zhHans: return FanSpeedStrings(title: "风扇转速", fanNameFormat: "风扇%d", rpmFormat: "%d RPM")
        case .zhTW: return FanSpeedStrings(title: "風扇轉速", fanNameFormat: "風扇%d", rpmFormat: "%d RPM")
        case .zhHK: return FanSpeedStrings(title: "風扇轉速", fanNameFormat: "風扇%d", rpmFormat: "%d RPM")
        case .uk: return FanSpeedStrings(title: "Швидкість вентилятора", fanNameFormat: "Вентилятор %d", rpmFormat: "%d об/хв")
        }
    }
}
