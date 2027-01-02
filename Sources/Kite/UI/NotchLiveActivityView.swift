import SwiftUI

/// Compact Dynamic Island-style live activity wings flanking the physical MacBook camera notch
/// (or a sleek top-center capsule on non-notched displays) while the main Kite notch HUD is tucked away.
public struct NotchLiveActivityView: View {
    @ObservedObject public var coordinator: KiteCoordinator
    @ObservedObject public var notchMetrics: NotchWindowMetrics

    public init(coordinator: KiteCoordinator, notchMetrics: NotchWindowMetrics) {
        self.coordinator = coordinator
        self.notchMetrics = notchMetrics
    }

    public var body: some View {
        let activity = coordinator.activeNotchLiveActivity

        Group {
            if let activity {
                if notchMetrics.hasPhysicalNotch {
                    notchedWings(for: activity)
                } else {
                    capsuleIndicator(for: activity)
                }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .scaleEffect(x: notchMetrics.isLiveActivityVisible ? 1.0 : 0.72, y: 1.0, anchor: .top)
        .opacity(notchMetrics.isLiveActivityVisible ? 1.0 : 0.0)
        .animation(.spring(response: 0.30, dampingFraction: 0.80), value: notchMetrics.isLiveActivityVisible)
        .contentShape(Rectangle())
        .onTapGesture {
            coordinator.performNotchHaptic(.alignment)
            coordinator.summon()
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: - Hardware-Merged Physical Notch Wings

    private func notchedWings(for activity: NotchLiveActivity) -> some View {
        let earRadius: CGFloat = 10
        let wingWidth: CGFloat = 58
        let height = max(32, notchMetrics.notchHeight)
        let shape = NotchIslandShape(topEarRadius: earRadius, bottomCornerRadius: 11)

        return HStack(spacing: 0) {
            leftIndicator(for: activity)
                .frame(width: wingWidth, height: height)

            Color.clear
                .frame(width: notchMetrics.notchCutoutWidth, height: height)

            rightIndicator(for: activity)
                .frame(width: wingWidth, height: height)
        }
        .padding(.horizontal, earRadius)
        .frame(width: notchMetrics.notchCutoutWidth + wingWidth * 2 + earRadius * 2, height: height)
        .background(shape.fill(Color.black))
        .clipShape(shape)
    }

    // MARK: - External Flat-Display Capsule Fallback

    private func capsuleIndicator(for activity: NotchLiveActivity) -> some View {
        HStack(spacing: 8) {
            leftIndicator(for: activity)
                .frame(width: 18, height: 18)

            Text(capsuleLabel(for: activity))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.90))
                .lineLimit(1)

            Spacer(minLength: 4)

            rightIndicator(for: activity)
        }
        .padding(.horizontal, 11)
        .frame(width: 220, height: 28)
        .background(
            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.94))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                )
        )
    }

    // MARK: - Indicators

    @ViewBuilder
    private func leftIndicator(for activity: NotchLiveActivity) -> some View {
        switch activity {
        case .playing:
            if let data = coordinator.mediaService.snapshot?.artworkData,
               let img = NSImage(data: data) {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.86))
            }
        case .timer:
            Image(systemName: "timer")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(GoogleGeminiPalette.yellow)
        default:
            AnimatedGeminiSparkle(
                state: sparkleState(for: activity),
                audioLevel: coordinator.inputAudioLevel,
                size: 15
            )
            .frame(width: 16, height: 16)
        }
    }

    @ViewBuilder
    private func rightIndicator(for activity: NotchLiveActivity) -> some View {
        switch activity {
        case .listening:
            LiveActivityWaveBars(color: GoogleGeminiPalette.blue, count: 3, active: true)
        case .thinking:
            LiveActivityPulseDots()
        case .acting(let step, _):
            HStack(spacing: 4) {
                Circle()
                    .fill(GoogleGeminiPalette.green)
                    .frame(width: 5, height: 5)
                Text("S\(step)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.86))
            }
        case .tour(let index, let total, _):
            Text("\(index)/\(total)")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.86))
        case .speaking:
            LiveActivityWaveBars(color: .white.opacity(0.85), count: 3, active: true)
        case .timer(let remaining, _):
            Text(remaining)
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.90))
        case .playing:
            LiveActivityWaveBars(color: GoogleGeminiPalette.green, count: 3, active: true)
        }
    }

    private func sparkleState(for activity: NotchLiveActivity) -> CompanionState {
        switch activity {
        case .listening:
            return .listening
        case .thinking(let detail):
            return .thinking(detail)
        case .acting(_, let intent):
            return .acting(intent: intent)
        case .tour(_, _, let title):
            return .guiding(title)
        case .speaking, .timer, .playing:
            return .summoned
        }
    }

    private func capsuleLabel(for activity: NotchLiveActivity) -> String {
        switch activity {
        case .listening:
            return "Listening"
        case .thinking:
            return "Thinking…"
        case .acting(let step, _):
            return "Step \(step)"
        case .tour(let index, let total, _):
            return "\(index)/\(total)"
        case .speaking:
            return "Speaking"
        case .timer(let remaining, let label):
            return "\(label) · \(remaining)"
        case .playing(let title, _):
            return title
        }
    }
}

// MARK: - Lightweight Activity Subviews

private struct LiveActivityWaveBars: View {
    let color: Color
    let count: Int
    let active: Bool

    private func barHeight(index: Int, time: TimeInterval) -> CGFloat {
        guard active else { return 4 }
        let freq: Double = 5.2 + Double(index) * 1.1
        let phase: Double = Double(index) * 1.25
        let wave: Double = 0.5 + 0.5 * sin(time * freq + phase)
        return CGFloat(4.0 + 9.0 * wave)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !active)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<count, id: \.self) { idx in
                    Capsule(style: .continuous)
                        .fill(color)
                        .frame(width: 2.5, height: barHeight(index: idx, time: t))
                }
            }
            .frame(height: 14)
        }
    }
}

private struct LiveActivityPulseDots: View {
    private func dotOpacity(index: Int, time: TimeInterval) -> Double {
        let wave = 0.5 + 0.5 * sin(time * 4.4 - Double(index) * 0.8)
        return 0.30 + 0.65 * wave
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 3.5) {
                ForEach(0..<3, id: \.self) { idx in
                    Circle()
                        .fill(Color.white.opacity(dotOpacity(index: idx, time: t)))
                        .frame(width: 4, height: 4)
                }
            }
        }
    }
}
