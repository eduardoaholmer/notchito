//
//  Views.swift
//  NotchitoPhone
//

import AVFoundation
import SwiftUI

enum Tone {
    static let move = Color(red: 1, green: 0.36, blue: 0.44)
    static let exercise = Color(red: 0.7, green: 0.92, blue: 0.3)
    static let stand = Color(red: 0.36, green: 0.88, blue: 0.9)
    static let water = Color(red: 0.36, green: 0.74, blue: 1)
    static let sleep = Color(red: 0.68, green: 0.55, blue: 1)
    static let heart = Color(red: 1, green: 0.45, blue: 0.4)
    static let steps = Color(red: 0.36, green: 0.84, blue: 0.58)
}

struct RootView: View {
    @State private var model = PhoneModel.shared

    var body: some View {
        ZStack {
            LinearGradient(colors: [.black, Color(white: 0.09)], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            if model.pairing == nil { PairView(model: model) } else { DayView(model: model) }
        }
        .animation(.smooth, value: model.pairing == nil)
    }
}

// MARK: - Pairing

struct PairView: View {
    @Bindable var model: PhoneModel
    @State private var camera = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var isScanning = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            if isScanning, camera == .authorized {
                Scanner(found: model.pair)
                    .frame(maxWidth: 320).aspectRatio(1, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 34, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 34, style: .continuous).stroke(.white.opacity(0.25), lineWidth: 1) }
                    .overlay { if model.isPairing { ProgressView().controlSize(.large).padding(26).background(.ultraThinMaterial, in: .circle) } }
                Text(model.isPairing ? "Looking for the Mac…" : "Point at the code on the Mac").font(.title3.bold())
            } else {
                Image(systemName: "macbook.and.iphone").font(.system(size: 64, weight: .light)).foregroundStyle(Tone.water)
                    .background { Circle().fill(Tone.water.opacity(0.3)).frame(width: 130, height: 130).blur(radius: 50) }
                Text("Your health, in the notch").font(.title.bold())
                Text("Shows your activity, steps, water, sleep, heart rate and workouts in Notchito on your Mac. No account and no server: the iPhone talks straight to the Mac on your Wi-Fi.")
                    .foregroundStyle(.secondary)
            }
            if model.pairingFailed {
                Text("Could not find the Mac. Use the same Wi-Fi, keep the code on its screen and allow Local Network for Notchito in Settings.")
                    .font(.callout).foregroundStyle(Tone.heart)
            }
            Spacer(minLength: 0)
            if camera == .denied || camera == .restricted {
                Text("Notchito needs the camera to read the code.").font(.callout).foregroundStyle(.secondary)
                WideButton(title: "Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            } else if !isScanning {
                Text("On the Mac: Notchito Settings → Panels → Pair an iPhone").font(.footnote).foregroundStyle(.secondary)
                WideButton(title: "Read the code") {
                    Task { _ = await AVCaptureDevice.requestAccess(for: .video); camera = AVCaptureDevice.authorizationStatus(for: .video); withAnimation(.smooth) { isScanning = true } }
                }
            } else {
                Button("Cancel") { withAnimation(.smooth) { isScanning = false; model.pairingFailed = false } }.frame(height: 50)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 28)
        .padding(.bottom, 14)
    }
}

struct WideButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text(title).font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: 52).background(.white, in: .capsule) }
            .buttonStyle(.plain)
    }
}

// MARK: - The day

struct DayView: View {
    let model: PhoneModel
    @State private var isUnpairing = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                status
                rings
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
                    tile("shoeprints.fill", "Steps", model.day?.steps.map { $0.formatted() }, Tone.steps)
                    tile("bed.double.fill", "Sleep", model.day?.sleepMinutes.map { "\($0 / 60) h \($0 % 60)" }, Tone.sleep)
                    tile("heart.fill", "Resting heart rate", model.day?.restingHeartRate.map { "\($0) bpm" }, Tone.heart)
                    tile("figure.run", "Workouts", model.day.map { "\($0.workouts.reduce(0) { $0 + $1.minutes }) min" }, Tone.exercise)
                }
                water
                history
                Button("Unpair this Mac", role: .destructive) { isUnpairing = true }
                    .padding(.vertical, 10)
                    .confirmationDialog("Stop sending Apple Health to this Mac?", isPresented: $isUnpairing, titleVisibility: .visible) {
                        Button("Unpair", role: .destructive, action: model.unpair)
                    }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.refresh() }
        .scrollIndicators(.hidden)
    }

    /// The same shape as the notch it talks to.
    private var status: some View {
        HStack(spacing: 9) {
            Circle().fill(model.link == .connected ? Tone.steps : .white.opacity(0.35)).frame(width: 8, height: 8)
                .shadow(color: Tone.steps.opacity(model.link == .connected ? 0.9 : 0), radius: 6)
            Text(verbatim: model.pairing?.mac ?? "").fontWeight(.semibold).lineLimit(1)
            Text(model.link == .connected ? "Connected" : model.link == .searching ? "Looking for the Mac…" : "Not connected").foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.subheadline)
        .padding(.horizontal, 18).frame(height: 38)
        .background(.black, in: .capsule)
        .overlay { Capsule().stroke(.white.opacity(0.14), lineWidth: 1) }
        .animation(.smooth, value: model.link)
        .accessibilityElement(children: .combine)
    }

    private var rings: some View {
        HStack(spacing: 24) {
            ZStack {
                Ring(value: model.day?.move, goal: model.day?.moveGoal, color: Tone.move)
                Ring(value: model.day?.exercise, goal: model.day?.exerciseGoal, color: Tone.exercise).padding(19)
                Ring(value: model.day?.stand, goal: model.day?.standGoal, color: Tone.stand).padding(38)
            }
            .frame(width: 148, height: 148)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 12) {
                goal("Move", model.day?.move, model.day?.moveGoal, "kcal", Tone.move)
                goal("Exercise", model.day?.exercise, model.day?.exerciseGoal, "min", Tone.exercise)
                goal("Stand", model.day?.stand, model.day?.standGoal, "h", Tone.stand)
            }
            Spacer(minLength: 0)
        }
        .card()
    }

    private func goal(_ title: LocalizedStringKey, _ value: Double?, _ goal: Double?, _ unit: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.footnote).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value.map { "\(Int($0.rounded()))" } ?? "–").font(.system(.title3, design: .rounded, weight: .bold)).foregroundStyle(color)
                if let goal, goal > 0 { Text(verbatim: "/\(Int(goal.rounded())) \(unit)").font(.system(.footnote, design: .rounded)).foregroundStyle(.secondary) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func tile(_ symbol: String, _ title: LocalizedStringKey, _ value: String?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.title3).foregroundStyle(color).frame(height: 24)
            Text(verbatim: value ?? "–").font(.system(.title2, design: .rounded, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .combine)
    }

    private var water: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "drop.fill").foregroundStyle(Tone.water)
                Text("Water").fontWeight(.semibold)
                Spacer()
                Text(verbatim: model.day.map { "\(($0.water ?? 0).formatted()) ml" } ?? "–").font(.system(.title3, design: .rounded, weight: .bold))
            }
            HStack(spacing: 10) {
                ForEach([250, 500], id: \.self) { amount in
                    Button { model.addWater(amount) } label: {
                        Label { Text(verbatim: "\(amount) ml") } icon: { Image(systemName: "plus") }
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Tone.water)
                            .frame(maxWidth: .infinity).frame(height: 44).background(Tone.water.opacity(0.16), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
            if model.waterFailed { Text("Allow Notchito to write water in Health → Sharing → Apps.").font(.footnote).foregroundStyle(Tone.heart) }
        }
        .card()
    }

    @ViewBuilder private var history: some View {
        if !model.history.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Last syncs").fontWeight(.semibold)
                ForEach(model.history.prefix(5)) { sync in
                    HStack(spacing: 10) {
                        Image(systemName: sync.kind == .water ? "drop.fill" : "arrow.up.circle.fill").foregroundStyle(sync.kind == .water ? Tone.water : .white.opacity(0.6)).frame(width: 22)
                        Text(sync.kind == .water ? "Water logged on the Mac" : "Readings sent")
                        Spacer()
                        Text(sync.date, format: .dateTime.hour().minute()).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
            .card()
        }
    }
}

private struct Ring: View {
    let value: Double?, goal: Double?
    let color: Color

    var body: some View {
        let progress = min(1, max(0.002, (value ?? 0) / max(1, goal ?? 1)))
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: 15)
            Circle().trim(from: 0, to: progress).stroke(color, style: StrokeStyle(lineWidth: 15, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .padding(7.5)
        .animation(.smooth(duration: 0.6), value: progress)
    }
}

private extension View {
    func card() -> some View {
        padding(18).background(.white.opacity(0.07), in: .rect(cornerRadius: 26, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(.white.opacity(0.06), lineWidth: 1) }
    }
}
