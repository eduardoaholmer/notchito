//
//  PanelStyle.swift
//  boringNotch
//
//  The pieces the island's panels are drawn with: what separates, what is pressed and what is measured.
//

import AppKit
import Defaults
import SwiftUI

enum PanelColor {
    static let event = Color(red: 0.29, green: 0.55, blue: 1)
    static let move = Color(red: 0.36, green: 0.84, blue: 0.58)
    static let water = Color(red: 0.36, green: 0.74, blue: 1)
    static let mindful = Color(red: 0.68, green: 0.55, blue: 1)
    static let focus = Color(red: 0.95, green: 0.62, blue: 0.32)
    static let warning = Color(red: 1, green: 0.45, blue: 0.4)
}

extension Font {
    static func panel(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    /// For readings: the figures keep their width while they change.
    static func reading(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

/// Separates two columns without boxing them in: the line fades out before it reaches the ends.
struct FadingDivider: View {
    var axis: Axis = .vertical

    var body: some View {
        let fade = Gradient(stops: [.init(color: .clear, location: 0), .init(color: .white.opacity(0.18), location: 0.25),
                                    .init(color: .white.opacity(0.18), location: 0.75), .init(color: .clear, location: 1)])
        if axis == .vertical {
            Rectangle().fill(LinearGradient(gradient: fade, startPoint: .top, endPoint: .bottom)).frame(width: 1)
        } else {
            Rectangle().fill(LinearGradient(gradient: fade, startPoint: .leading, endPoint: .trailing)).frame(height: 1)
        }
    }
}

/// A small round button, for the header and for the end of a row.
struct RoundIconButton: View {
    let symbol: String
    let title: LocalizedStringKey
    var isOn = false
    var tint: Color = .white
    var diameter: CGFloat = 24
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: diameter * 0.46, weight: .semibold))
                .foregroundStyle(isOn ? .black : tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: diameter, height: diameter)
                .background(isOn ? AnyShapeStyle(tint) : AnyShapeStyle(.white.opacity(isHovering ? 0.22 : 0.1)), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(IslandPressStyle())
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A button with words. The filled one is the page's main action.
struct PillButton: View {
    let title: LocalizedStringKey
    var symbol: String?
    var tint: Color = .white
    var isFilled = false
    var isCompact = true
    let action: () -> Void
    @State private var isHovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title).lineLimit(1)
            }
            .font(.panel(isCompact ? 11 : 13, .semibold))
            .foregroundStyle(isFilled ? .black : tint)
            .padding(.horizontal, isCompact ? 11 : 16)
            .frame(height: isCompact ? 24 : 32)
            .background(isFilled ? tint.opacity(isHovering ? 1 : 0.92) : tint.opacity(isHovering ? 0.26 : 0.14), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(IslandPressStyle())
        .opacity(isEnabled ? 1 : 0.4)
        .onHover { isHovering = $0 }
        .animation(.smooth(duration: 0.15), value: isHovering)
    }
}

/// One of a few choices, side by side.
struct PillPicker<Value: Hashable>: View {
    let options: [(value: Value, title: String, count: Int?)]
    @Binding var selection: Value
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                let isSelected = option.value == selection
                Button { withAnimation(.smooth(duration: 0.25)) { selection = option.value } } label: {
                    HStack(spacing: 4) {
                        Text(verbatim: option.title)
                        if let count = option.count, count > 0 { Text(verbatim: "\(count)").opacity(0.55) }
                    }
                    .font(.panel(11, .semibold))
                    .foregroundStyle(isSelected ? .black : .white.opacity(0.8))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(height: 23)
                    .background {
                        if isSelected {
                            Capsule().fill(.white.opacity(0.94)).matchedGeometryEffect(id: "selection", in: namespace)
                        } else {
                            Capsule().fill(.white.opacity(0.08))
                        }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(IslandPressStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// Progress around a circle. Past the goal it stays full.
struct RingView: View {
    let progress: Double
    let color: Color
    var lineWidth: CGFloat = 8

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(AngularGradient(colors: [color.opacity(0.75), color], center: .center,
                                        startAngle: .zero, endAngle: .degrees(360 * max(0.01, min(1, progress)))),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .animation(.smooth(duration: 0.5), value: progress)
    }
}

/// A thin line that fills from the left.
struct MeterBar: View {
    let value: Double
    var color: Color = PanelColor.event
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(.white.opacity(0.12))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: max(height, geometry.size.width * min(1, max(0, value))))
                }
        }
        .frame(height: height)
        .animation(.smooth, value: value)
        .accessibilityHidden(true)
    }
}

/// Small capitals over a group.
struct PanelCaption: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title)
            .font(.panel(9.5, .semibold))
            .kerning(0.7)
            .textCase(.uppercase)
            .foregroundStyle(.white.opacity(0.45))
            .lineLimit(1)
    }
}

/// What a page says when it has nothing to show, or needs something first.
struct PanelMessage: View {
    let symbol: String
    let title: LocalizedStringKey
    var detail: LocalizedStringKey?
    var tint: Color = .white
    var action: (title: LocalizedStringKey, perform: () -> Void)?

    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(tint)
                .background { Circle().fill(tint.opacity(0.28)).frame(width: 46, height: 46).blur(radius: 16) }
                .padding(.bottom, 2)
            Text(title).font(.panel(14, .semibold)).foregroundStyle(.white)
            if let detail {
                Text(detail).font(.panel(11.5)).foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 380)
            }
            if let action { PillButton(title: action.title, isFilled: true, isCompact: false, action: action.perform).padding(.top, 5) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// Lets a list run under the edges of the page instead of being cut by them.
    func fadingEdges(top: CGFloat = 10, bottom: CGFloat = 18) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: top)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: bottom)
            }
        }
    }

    func panelCard(cornerRadius: CGFloat = 14, opacity: Double = 0.07) -> some View {
        background(.white.opacity(opacity), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

// MARK: - Glass

/// What is behind the window, blurred. SwiftUI's clipping does not reach this kind of material, so its own layer does it.
struct BehindWindowBlur: NSViewRepresentable {
    var bottomRadius: CGFloat = 0
    var allCorners = false
    var material: NSVisualEffectView.Material = .hudWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.layer?.cornerRadius = bottomRadius
        view.layer?.cornerCurve = .continuous
        // An unflipped view keeps its bottom at the smallest y.
        view.layer?.maskedCorners = allCorners
            ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        view.layer?.masksToBounds = true
    }
}

/// The island's own black, which joins it to the camera, and dissolves into glass towards the bottom while it is open.
struct IslandBackdrop: View {
    let isOpen: Bool
    let page: NotchViews
    let sideInset: CGFloat
    let bottomRadius: CGFloat
    @Default(.islandGlass) private var glass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isGlass: Bool { glass && isOpen && !reduceTransparency }

    var body: some View {
        ZStack {
            if isGlass {
                BehindWindowBlur(bottomRadius: bottomRadius)
                    .padding(.horizontal, sideInset)
                    .transition(.opacity)
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.45),
                                       .init(color: .black.opacity(0.88), location: 0.72), .init(color: .black.opacity(0.62), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                Color.black
            }
            if isOpen, page == .weather { WeatherBackdrop().transition(.opacity) }
        }
        .animation(.smooth(duration: 0.4), value: page)
    }
}

/// A thread of light along the bottom edge.
struct IslandRim: View {
    let shape: NotchShape
    let isOpen: Bool
    @Default(.islandGlass) private var glass

    var body: some View {
        shape
            .stroke(LinearGradient(stops: [.init(color: .clear, location: 0.55), .init(color: .white.opacity(0.32), location: 1)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 1)
            .opacity(glass && isOpen ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Time

enum PanelTime {
    /// "1 h 20 min", in the person's language.
    static func short(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60)"
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded(.up))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    static func hour(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }
}
