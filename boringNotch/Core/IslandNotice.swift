//
//  IslandNotice.swift
//  boringNotch
//
//  What the closed island tells for a moment, and what it keeps in sight while it lasts.
//

import SwiftUI
import Toolkit

@MainActor
final class IslandNotices: ObservableObject {
    static let shared = IslandNotices()

    @Published private(set) var current: ToolkitNotice?
    /// A notice under the pointer waits for it to leave.
    var isHovered = false
    private var hideTask: Task<Void, Never>?

    /// False when nobody would see it, so the sender can use another way.
    func show(_ notice: ToolkitNotice) -> Bool {
        let island = IslandController.shared
        guard !island.isOpen, let model = island.viewModel, !model.hideOnClosed,
              notice.priority >= current?.priority ?? 0 else { return false }
        withAnimation(BoringViewModel.resizing) { current = notice }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(notice.duration))
            while !Task.isCancelled, self?.isHovered == true { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
        return true
    }

    func dismiss() {
        hideTask?.cancel()
        guard current != nil else { return }
        withAnimation(BoringViewModel.resizing) { current = nil }
    }
}

struct IslandNoticeView: View {
    let notice: ToolkitNotice
    let notchHeight: CGFloat

    static let width: CGFloat = 380
    private static let rowHeight: CGFloat = 48

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: notchHeight)
            HStack(spacing: 10) {
                icon.frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: notice.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                    if notice.level == nil, !notice.detail.isEmpty {
                        Text(verbatim: notice.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.gray)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 6)
                if let level = notice.level {
                    Capsule().fill(.white.opacity(0.18))
                        .frame(width: 120, height: 5)
                        .overlay(alignment: .leading) {
                            Capsule().fill(.white).frame(width: 120 * min(1, max(0, level)))
                        }
                    Text(verbatim: notice.detail)
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.gray)
                        .lineLimit(1)
                        .frame(minWidth: 34, alignment: .trailing)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: Self.rowHeight)
        }
        .frame(width: Self.width)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var icon: some View {
        if let image = notice.icon {
            Image(nsImage: image).resizable().scaledToFit()
        } else {
            Image(systemName: notice.symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white.opacity(0.12), in: .circle)
        }
    }
}

/// Something under way: its sign on one side of the notch, how it is going on the other.
struct IslandActivityView: View {
    let activity: ToolkitActivity
    let notchWidth: CGFloat
    let height: CGFloat

    static let sideWidth: CGFloat = 64

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: activity.symbol)
                .padding(.leading, 8)
                .frame(width: Self.sideWidth, alignment: .leading)
            Color.black.frame(width: notchWidth)
            reading
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(.trailing)
                .padding(.trailing, 8)
                .frame(width: Self.sideWidth, alignment: .trailing)
        }
        .font(.system(.subheadline, design: .rounded).weight(.semibold))
        .foregroundStyle(activity.tint)
        .frame(height: height)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: activity.title))
    }

    @ViewBuilder private var reading: some View {
        switch activity.reading {
        case .text(let text): Text(verbatim: text)
        case .since(let date): Text(date, style: .timer)
        case .progress(let fraction): Text(fraction, format: .percent.precision(.fractionLength(0)))
        }
    }
}
