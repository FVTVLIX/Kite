import SwiftUI

// MARK: - Official Google Gemini 4-Color Brand Palette

public enum GoogleGeminiPalette {
    public static let blue   = Color(red: 0.259, green: 0.522, blue: 0.957) // #4285F4
    public static let red    = Color(red: 0.918, green: 0.263, blue: 0.208) // #EA4335
    public static let yellow = Color(red: 0.984, green: 0.737, blue: 0.020) // #FBBC05
    public static let green  = Color(red: 0.204, green: 0.659, blue: 0.325) // #34A853

    /// Smooth Google 4-color cycle matching the official Gemini star logo.
    public static let fourColorCycle: [Color] = [
        blue,
        green,
        yellow,
        red,
        blue
    ]

    public static func angularGradient(angleDegrees: Double) -> AngularGradient {
        AngularGradient(
            gradient: Gradient(stops: [
                .init(color: blue,   location: 0.00),
                .init(color: blue,   location: 0.16),
                .init(color: green,  location: 0.38),
                .init(color: yellow, location: 0.60),
                .init(color: red,    location: 0.80),
                .init(color: blue,   location: 1.00)
            ]),
            center: .center,
            angle: .degrees(angleDegrees)
        )
    }

    public static let strokeGradient = LinearGradient(
        colors: [blue.opacity(0.9), red.opacity(0.75), yellow.opacity(0.8), green.opacity(0.85)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

// MARK: - Official Google Gemini 4-Point Cubic-Bezier Star Shape

public struct GeminiSparkleShape: Shape {
    /// Controls the cubic-bezier handle pull of Google's Gemini star:
    /// `0.50` gives a soft, fuller Google Gemini silhouette; `0.58` blooms gently while thinking.
    public var handleRatio: CGFloat

    public init(innerRatio: CGFloat = 0.50) {
        self.handleRatio = innerRatio
    }

    public var animatableData: CGFloat {
        get { handleRatio }
        set { handleRatio = newValue }
    }

    public func path(in rect: CGRect) -> Path {
        let cx = rect.midX
        let cy = rect.midY
        // Slightly inset so the soft rounded stroke tips stay cleanly inside `rect`
        let pad = min(rect.width, rect.height) * 0.06
        let rx = max(1, rect.width / 2 - pad)
        let ry = max(1, rect.height / 2 - pad)
        let h = min(max(handleRatio, 0.38), 0.64)
        let hx = rx * h
        let hy = ry * h

        var path = Path()
        path.move(to: CGPoint(x: cx, y: cy - ry))
        path.addCurve(
            to: CGPoint(x: cx + rx, y: cy),
            control1: CGPoint(x: cx, y: cy - hy),
            control2: CGPoint(x: cx + hx, y: cy)
        )
        path.addCurve(
            to: CGPoint(x: cx, y: cy + ry),
            control1: CGPoint(x: cx + hx, y: cy),
            control2: CGPoint(x: cx, y: cy + hy)
        )
        path.addCurve(
            to: CGPoint(x: cx - rx, y: cy),
            control1: CGPoint(x: cx, y: cy + hy),
            control2: CGPoint(x: cx - hx, y: cy)
        )
        path.addCurve(
            to: CGPoint(x: cx, y: cy - ry),
            control1: CGPoint(x: cx - hx, y: cy),
            control2: CGPoint(x: cx, y: cy - hy)
        )
        path.closeSubpath()
        return path
    }
}

// MARK: - Animated Official Google Gemini Star

public struct AnimatedGeminiSparkle: View {
    public let state: CompanionState
    public let audioLevel: Double
    public var size: CGFloat = 24

    public init(state: CompanionState, audioLevel: Double, size: CGFloat = 24) {
        self.state = state
        self.audioLevel = audioLevel
        self.size = size
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !isAnimatedState)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let style = animationParameters(at: t)
            let starGradient = GoogleGeminiPalette.angularGradient(angleDegrees: style.gradientAngle)
            let tipRoundStroke = max(1.6, size * 0.10)

            ZStack {
                // Expanding Google 4-color wave rings ONLY when actively listening / dictating
                if case .listening = state {
                    ForEach(0..<2, id: \.self) { idx in
                        let phase = (t * 0.85 + Double(idx) * 0.5).truncatingRemainder(dividingBy: 1.0)
                        Circle()
                            .stroke(
                                GoogleGeminiPalette.angularGradient(angleDegrees: style.gradientAngle + Double(idx) * 90),
                                lineWidth: 1.4
                            )
                            .frame(
                                width: size * (1.0 + CGFloat(phase) * 1.1),
                                height: size * (1.0 + CGFloat(phase) * 1.1)
                            )
                            .opacity((1.0 - phase) * (0.45 + audioLevel * 0.45))
                    }
                }

                // Soft-tipped Official Google 4-Color Gemini Star (completely still at rest)
                GeminiSparkleShape(innerRatio: style.handleRatio)
                    .fill(starGradient)
                    .overlay(
                        GeminiSparkleShape(innerRatio: style.handleRatio)
                            .stroke(
                                starGradient,
                                style: StrokeStyle(lineWidth: tipRoundStroke, lineCap: .round, lineJoin: .round)
                            )
                    )
                    .overlay(
                        GeminiSparkleShape(innerRatio: style.handleRatio)
                            .fill(
                                RadialGradient(
                                    colors: [Color.white.opacity(style.glimmerOpacity), Color.clear],
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: size * 0.36
                                )
                            )
                    )
                    .frame(width: size, height: size)
                    .scaleEffect(style.scale)
                    .rotationEffect(.degrees(style.rotation))
                    .shadow(color: style.shadowColor.opacity(style.shadowOpacity), radius: style.shadowRadius, x: 0, y: 1.5)
            }
        }
    }

    private var isAnimatedState: Bool {
        switch state {
        case .listening, .thinking, .acting, .confirming:
            return true
        case .dormant, .summoned, .guiding, .error:
            return false
        }
    }

    private struct AnimationParams {
        let scale: CGFloat
        let rotation: Double
        let gradientAngle: Double
        let handleRatio: CGFloat
        let glimmerOpacity: Double
        let shadowColor: Color
        let shadowOpacity: Double
        let shadowRadius: CGFloat
    }

    private func animationParameters(at t: TimeInterval) -> AnimationParams {
        let audioBoost = CGFloat(audioLevel) * 0.18

        switch state {
        case .dormant, .summoned, .guiding:
            // Completely stationary — no swaying, rocking, or pulsing until there's a call to action!
            return AnimationParams(
                scale: 1.0,
                rotation: 0,
                gradientAngle: -35,
                handleRatio: 0.50,
                glimmerOpacity: 0.18,
                shadowColor: GoogleGeminiPalette.blue,
                shadowOpacity: 0.28,
                shadowRadius: 5
            )
        case .listening:
            return AnimationParams(
                scale: CGFloat(1.0 + 0.03 * sin(t * 3.0)) + audioBoost,
                rotation: 0,
                gradientAngle: -35 + (t * 75).truncatingRemainder(dividingBy: 360),
                handleRatio: 0.51 + CGFloat(audioLevel) * 0.06,
                glimmerOpacity: 0.30 + audioLevel * 0.25,
                shadowColor: GoogleGeminiPalette.blue,
                shadowOpacity: 0.42,
                shadowRadius: 8
            )
        case .thinking:
            // Smooth Google 90° spin + flowing 4-color shuffle + soft inner glimmer
            let cycle = t * 0.90
            let step = floor(cycle)
            let frac = cycle - step
            let eased = frac < 0.5
                ? 4 * frac * frac * frac
                : 1 - pow(-2 * frac + 2, 3) / 2
            let rotation = (step + eased) * 90.0
            let bloom = 0.49 + 0.08 * sin(frac * .pi)
            let glimmer = 0.22 + 0.34 * sin(frac * .pi)
            return AnimationParams(
                scale: CGFloat(0.98 + 0.07 * sin(frac * .pi)),
                rotation: rotation,
                gradientAngle: -35 + (t * 145).truncatingRemainder(dividingBy: 360),
                handleRatio: CGFloat(bloom),
                glimmerOpacity: glimmer,
                shadowColor: GoogleGeminiPalette.blue,
                shadowOpacity: 0.48,
                shadowRadius: 9
            )
        case .acting:
            return AnimationParams(
                scale: 1.04 + CGFloat(0.04 * sin(t * 6.5)),
                rotation: (t * 120).truncatingRemainder(dividingBy: 360),
                gradientAngle: -35 + (t * 170).truncatingRemainder(dividingBy: 360),
                handleRatio: 0.48,
                glimmerOpacity: 0.38,
                shadowColor: GoogleGeminiPalette.green,
                shadowOpacity: 0.48,
                shadowRadius: 9
            )
        case .confirming:
            return AnimationParams(
                scale: CGFloat(1.0 + 0.04 * sin(t * 4.0)),
                rotation: 0,
                gradientAngle: 35,
                handleRatio: 0.51,
                glimmerOpacity: 0.30,
                shadowColor: GoogleGeminiPalette.yellow,
                shadowOpacity: 0.45,
                shadowRadius: 8
            )
        case .error:
            return AnimationParams(
                scale: 1.0,
                rotation: 0,
                gradientAngle: 180,
                handleRatio: 0.50,
                glimmerOpacity: 0.16,
                shadowColor: GoogleGeminiPalette.red,
                shadowOpacity: 0.35,
                shadowRadius: 6
            )
        }
    }
}

// MARK: - Lightweight Layout State for Dedicated Zero-Redraw Cursor Star Window

@MainActor
public final class StarWindowLayout: ObservableObject {
    @Published public var placeBubbleOnLeft: Bool = false

    public init() {}
}

/// Dedicated compact view hosted inside `OverlayWindowController.starWindow`.
/// Because the window itself moves via hardware-accelerated `NSWindow.setFrameOrigin`,
/// normal mouse motion triggers ZERO SwiftUI redraws and ZERO full-screen WindowServer compositing!
public struct KiteCursorStarView: View {
    @ObservedObject public var coordinator: KiteCoordinator
    @ObservedObject public var layout: StarWindowLayout

    public static let compactSize = CGSize(width: 48, height: 48)
    public static let expandedSize = CGSize(width: 304, height: 196)
    public static let starCenterInset: CGFloat = 24

    public init(coordinator: KiteCoordinator, layout: StarWindowLayout) {
        self.coordinator = coordinator
        self.layout = layout
    }

    public var body: some View {
        let showBubble = coordinator.shouldShowCursorBubble
        let maxBubbleWidth: CGFloat = hasSubstantialBubbleResponse ? 236 : 168
        let starSize = CGFloat(min(max(coordinator.settings.starSize, 18), 34))

        Group {
            if showBubble {
                HStack(alignment: .top, spacing: 6) {
                    if layout.placeBubbleOnLeft {
                        Spacer(minLength: 0)
                        cursorSpeechBubble(maxWidth: maxBubbleWidth, pointsRight: true)
                            .transition(.asymmetric(
                                insertion: .scale(scale: 0.86, anchor: .topTrailing).combined(with: .opacity),
                                removal: .opacity
                            ))
                    }

                    AnimatedGeminiSparkle(
                        state: coordinator.state,
                        audioLevel: effectiveAudioLevel,
                        size: starSize
                    )
                    .frame(width: max(26, starSize + 4), height: max(26, starSize + 4))

                    if !layout.placeBubbleOnLeft {
                        cursorSpeechBubble(maxWidth: maxBubbleWidth, pointsRight: false)
                            .transition(.asymmetric(
                                insertion: .scale(scale: 0.86, anchor: .topLeading).combined(with: .opacity),
                                removal: .opacity
                            ))
                        Spacer(minLength: 0)
                    }
                }
                .padding(.top, max(4, Self.starCenterInset - max(26, starSize + 4) / 2))
                .padding(.horizontal, max(4, Self.starCenterInset - max(26, starSize + 4) / 2))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                AnimatedGeminiSparkle(
                    state: coordinator.state,
                    audioLevel: effectiveAudioLevel,
                    size: starSize
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.85), value: showBubble)
        .animation(.spring(response: 0.22, dampingFraction: 0.85), value: coordinator.cursorBubbleText)
    }

    private var effectiveAudioLevel: Double {
        let live = max(coordinator.inputAudioLevel, coordinator.outputAudioLevel)
        if coordinator.isSpeakingReply {
            return max(live, 0.32)
        }
        return live
    }

    private var hasSubstantialBubbleResponse: Bool {
        !coordinator.cursorBubbleText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private func cursorSpeechBubble(maxWidth: CGFloat, pointsRight: Bool) -> some View {
        let isBusyThinking: Bool = {
            if case .thinking = coordinator.state { return true }
            return false
        }()
        let isListening: Bool = {
            if case .listening = coordinator.state { return true }
            return false
        }()
        let bodyText: String = {
            if coordinator.isDictating {
                return coordinator.promptText.isEmpty ? "Listening…" : "“\(coordinator.promptText)”"
            }
            if hasSubstantialBubbleResponse {
                return coordinator.cursorBubbleText
            }
            if isBusyThinking {
                return coordinator.state.statusLabel
            }
            if case .acting(let intent) = coordinator.state {
                return intent
            }
            if case .confirming(let conf) = coordinator.state {
                return "Approve: \(conf.summary)"
            }
            if isListening {
                return coordinator.liveInputCaption.isEmpty ? "Listening…" : "“\(coordinator.liveInputCaption)”"
            }
            return coordinator.state.statusLabel
        }()

        ShiningCursorBubble(
            text: bodyText,
            maxWidth: maxWidth,
            pointsRight: pointsRight,
            showWaveform: coordinator.isSpeakingReply || coordinator.outputAudioLevel > 0.08 || coordinator.isDictating || isListening,
            colorSpeed: coordinator.settings.bubbleColorSpeed
        )
    }
}

// MARK: - On-Demand Full-Screen Overlay (Highlights, Edge Aura & Region Lasso Only)

public struct KiteOverlayView: View {
    @ObservedObject public var coordinator: KiteCoordinator

    public init(coordinator: KiteCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        GeometryReader { geo in
            let size = geo.size

            ZStack(alignment: .topLeading) {
                // 1. Subtle Google 4-color screen-edge glow while actively listening, thinking, or acting
                if coordinator.shouldShowEdgeAura {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(
                            GoogleGeminiPalette.strokeGradient.opacity(0.55),
                            lineWidth: 2.5
                        )
                        .blur(radius: 3)
                        .ignoresSafeArea()
                        .transition(.opacity)
                }

                // 2. Single Focused Highlight Box (or active click ripple)
                ForEach(coordinator.annotations) { annotation in
                    AnnotationOverlayItem(annotation: annotation, canvasSize: size)
                }

                // 3. Region Select Overlay (Drag Box to Ask)
                if coordinator.isSelectingRegion {
                    RegionSelectOverlayView(
                        canvasSize: size,
                        onComplete: { rect in coordinator.completeRegionSelect(rect) },
                        onCancel: { coordinator.cancelRegionSelect() }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea()
        .allowsHitTesting(coordinator.isSelectingRegion)
    }
}

// MARK: - HeyClicky-Style Compact Shining Cursor Speech Bubble (No "Gemini" Header, Crisp White Text)

private struct ShiningCursorBubble: View {
    let text: String
    let maxWidth: CGFloat
    let pointsRight: Bool
    let showWaveform: Bool
    let colorSpeed: Double

    @State private var appeared = false
    @State private var displayedText = ""
    @State private var revealTask: Task<Void, Never>?

    var body: some View {
        // Serene, slow color drift across Google's 4 brand colors (speed customizable in Settings)
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            let clampedSpeed = min(max(colorSpeed, 0.4), 2.0)
            let slowPhase = t * 0.22 * clampedSpeed
            let wave1 = sin(slowPhase) * 0.16
            let wave2 = cos(slowPhase * 0.78) * 0.16

            HStack(alignment: .top, spacing: 6) {
                Text(displayedText.isEmpty ? text : displayedText)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.24), radius: 1.5, y: 0.8)
                    .lineSpacing(1.8)
                    .lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)

                if showWaveform {
                    Image(systemName: "waveform")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.top, 1.5)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7.5)
            .frame(minWidth: 72, maxWidth: maxWidth, alignment: .leading)
            .fixedSize(horizontal: text.count < 24, vertical: true)
            .background(
                ZStack {
                    LinearGradient(
                        gradient: Gradient(stops: [
                            .init(color: Color(red: 0.17, green: 0.45, blue: 0.93), location: 0.00),
                            .init(color: Color(red: 0.18, green: 0.56, blue: 0.56), location: min(max(0.36 + wave1, 0.18), 0.54)),
                            .init(color: Color(red: 0.20, green: 0.61, blue: 0.36), location: min(max(0.68 + wave2, 0.50), 0.84)),
                            .init(color: Color(red: 0.84, green: 0.32, blue: 0.25), location: 1.00)
                        ]),
                        startPoint: UnitPoint(x: pointsRight ? 1.0 : 0.0, y: 0.0 + wave1 * 0.5),
                        endPoint: UnitPoint(x: pointsRight ? 0.0 : 1.0, y: 1.0 + wave2 * 0.5)
                    )

                    RadialGradient(
                        colors: [GoogleGeminiPalette.yellow.opacity(0.26), Color.clear],
                        center: UnitPoint(x: (pointsRight ? 0.24 : 0.76) + wave1 * 0.55, y: 0.82 + wave2 * 0.32),
                        startRadius: 4,
                        endRadius: maxWidth * 0.55
                    )

                    Color.black.opacity(0.16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.48),
                                Color.white.opacity(0.16)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.85
                    )
            )
            .shadow(color: GoogleGeminiPalette.blue.opacity(0.34), radius: 11, x: 0, y: 4)
            .shadow(color: .black.opacity(0.24), radius: 6, x: 0, y: 2)
            .scaleEffect(appeared ? 1.0 : 0.88, anchor: pointsRight ? .topTrailing : .topLeading)
            .offset(y: appeared ? 0 : 4)
            .opacity(appeared ? 1.0 : 0.0)
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: displayedText.count)
            .onAppear {
                syncDisplayedText(to: text)
                withAnimation(.spring(response: 0.30, dampingFraction: 0.78)) {
                    appeared = true
                }
            }
            .onChange(of: text) { _, newValue in
                syncDisplayedText(to: newValue)
            }
            .onDisappear {
                revealTask?.cancel()
            }
        }
    }

    /// HeyClicky-style fluid word-by-word glide reveal as streamed tokens arrive.
    private func syncDisplayedText(to target: String) {
        revealTask?.cancel()
        if !target.hasPrefix(displayedText) {
            if target.count <= 24 {
                displayedText = target
                return
            }
            displayedText = ""
        }
        guard displayedText != target else { return }

        let remainder = String(target.dropFirst(displayedText.count))
        let words = remainder.split(separator: " ", omittingEmptySubsequences: false)
        if words.count <= 2 {
            withAnimation(.easeOut(duration: 0.10)) {
                displayedText = target
            }
            return
        }

        revealTask = Task { @MainActor in
            var current = displayedText
            for (idx, word) in words.enumerated() {
                if Task.isCancelled { return }
                if idx > 0 { current += " " }
                current += word
                withAnimation(.easeOut(duration: 0.08)) {
                    displayedText = current
                }
                try? await Task.sleep(nanoseconds: 22_000_000)
            }
            displayedText = target
        }
    }
}

// MARK: - Single Focus Highlight & Click Ripple Renderer

private struct AnnotationOverlayItem: View {
    let annotation: OverlayAnnotation
    let canvasSize: CGSize

    var body: some View {
        switch annotation.kind {
        case .box, .circle, .badge:
            if let normRect = annotation.rect {
                let rect = CoordinateMapper.toOverlayRect(normRect, canvasSize: canvasSize)
                let boxW = max(rect.width, 28)
                let boxH = max(rect.height, 28)
                let cornerR: CGFloat = annotation.kind == .circle ? boxH / 2 : 11
                TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
                    let pulse = 0.5 + 0.5 * sin(timeline.date.timeIntervalSinceReferenceDate * 2.6)
                    ZStack(alignment: .topLeading) {
                        // Soft outer contrast halo so highlights read crisply on both bright & dark windows
                        RoundedRectangle(cornerRadius: cornerR + 1, style: .continuous)
                            .stroke(Color.black.opacity(0.28), lineWidth: 4.5)
                            .frame(width: boxW, height: boxH)
                            .position(x: rect.midX, y: rect.midY)

                        RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                            .stroke(
                                GoogleGeminiPalette.strokeGradient,
                                lineWidth: 2.5
                            )
                            .background(
                                RoundedRectangle(cornerRadius: cornerR, style: .continuous)
                                    .fill(GoogleGeminiPalette.blue.opacity(0.06 + 0.04 * pulse))
                            )
                            .shadow(color: GoogleGeminiPalette.blue.opacity(0.35 + 0.20 * pulse), radius: 9 + 3 * pulse)
                            .frame(width: boxW, height: boxH)
                            .position(x: rect.midX, y: rect.midY)

                        if let label = annotation.label, !label.isEmpty {
                            HStack(spacing: 5) {
                                GeminiSparkleShape(innerRatio: 0.43)
                                    .fill(GoogleGeminiPalette.angularGradient(angleDegrees: -35))
                                    .frame(width: 10, height: 10)
                                Text(label)
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.94))
                                    .overlay(Capsule().stroke(GoogleGeminiPalette.blue.opacity(0.75), lineWidth: 0.9))
                                    .shadow(color: .black.opacity(0.35), radius: 6)
                            )
                            .position(
                                x: min(max(rect.midX, 90), canvasSize.width - 90),
                                y: rect.minY > 36 ? (rect.minY - 16) : min(canvasSize.height - 24, rect.maxY + 16)
                            )
                        }
                    }
                    .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
                }
            }

        case .arrow:
            if let startNorm = annotation.startPoint, let endNorm = annotation.endPoint {
                let start = CoordinateMapper.toOverlayPoint(startNorm, canvasSize: canvasSize)
                let end = CoordinateMapper.toOverlayPoint(endNorm, canvasSize: canvasSize)
                ZStack {
                    CurvedArrowPath(start: start, end: end)
                        .stroke(
                            GoogleGeminiPalette.strokeGradient,
                            style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round)
                        )
                        .shadow(color: GoogleGeminiPalette.blue.opacity(0.55), radius: 6)

                    if let label = annotation.label, !label.isEmpty {
                        Text(label)
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.92)))
                            .position(x: start.x, y: max(20, start.y - 22))
                    }
                }
            }

        case .clickRipple:
            if let ptNorm = annotation.startPoint {
                let pt = CoordinateMapper.toOverlayPoint(ptNorm, canvasSize: canvasSize)
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                    let elapsed = timeline.date.timeIntervalSince(annotation.createdAt)
                    let progress = min(max(elapsed / (annotation.duration ?? 0.75), 0), 1)
                    ZStack {
                        Circle()
                            .stroke(GoogleGeminiPalette.blue.opacity(1.0 - progress), lineWidth: 2.8 * (1.0 - progress) + 0.5)
                            .frame(width: 16 + progress * 58, height: 16 + progress * 58)
                        Circle()
                            .fill(Color.white.opacity((1.0 - progress) * 0.75))
                            .frame(width: 9 * (1.0 - progress), height: 9 * (1.0 - progress))
                    }
                    .position(pt)
                }
            }
        }
    }
}

// MARK: - Interactive Region Selection Overlay (Drag Box to Ask)

private struct RegionSelectOverlayView: View {
    let canvasSize: CGSize
    let onComplete: (NormalizedRect) -> Void
    let onCancel: () -> Void

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.22)
                .ignoresSafeArea()

            HStack(spacing: 8) {
                GeminiSparkleShape(innerRatio: 0.43)
                    .fill(GoogleGeminiPalette.angularGradient(angleDegrees: -35))
                    .frame(width: 14, height: 14)
                Text("Drag around one area to ask Gemini · Click to cancel")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                Capsule()
                    .fill(Color(red: 0.11, green: 0.12, blue: 0.15).opacity(0.92))
                    .overlay(Capsule().stroke(GoogleGeminiPalette.strokeGradient, lineWidth: 1.2))
            )
            .padding(.top, 44)

            if let rect = currentRect, rect.width > 4, rect.height > 4 {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(GoogleGeminiPalette.blue.opacity(0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(GoogleGeminiPalette.strokeGradient, lineWidth: 2.5)
                    )
                    .shadow(color: GoogleGeminiPalette.blue.opacity(0.5), radius: 10)
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .local)
                .onChanged { value in
                    if dragStart == nil {
                        dragStart = value.startLocation
                    }
                    dragCurrent = value.location
                }
                .onEnded { _ in
                    guard let rect = currentRect, rect.width >= 16, rect.height >= 16 else {
                        dragStart = nil
                        dragCurrent = nil
                        onCancel()
                        return
                    }
                    let norm = NormalizedRect(
                        x: Double(rect.minX / max(1, canvasSize.width)) * 1000.0,
                        y: Double(rect.minY / max(1, canvasSize.height)) * 1000.0,
                        width: Double(rect.width / max(1, canvasSize.width)) * 1000.0,
                        height: Double(rect.height / max(1, canvasSize.height)) * 1000.0
                    )
                    dragStart = nil
                    dragCurrent = nil
                    onComplete(norm)
                }
        )
        .onTapGesture(count: 1) {
            onCancel()
        }
    }

    private var currentRect: CGRect? {
        guard let start = dragStart, let curr = dragCurrent else { return nil }
        return CGRect(
            x: min(start.x, curr.x),
            y: min(start.y, curr.y),
            width: abs(curr.x - start.x),
            height: abs(curr.y - start.y)
        )
    }
}

private struct CurvedArrowPath: Shape {
    let start: CGPoint
    let end: CGPoint

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let control = CGPoint(x: mid.x - dy * 0.16, y: mid.y + dx * 0.16)

        path.move(to: start)
        path.addQuadCurve(to: end, control: control)

        let angle = atan2(end.y - control.y, end.x - control.x)
        let headLen: CGFloat = 14
        let spread: CGFloat = .pi / 6.5

        let p1 = CGPoint(
            x: end.x - headLen * cos(angle - spread),
            y: end.y - headLen * sin(angle - spread)
        )
        let p2 = CGPoint(
            x: end.x - headLen * cos(angle + spread),
            y: end.y - headLen * sin(angle + spread)
        )
        path.move(to: p1)
        path.addLine(to: end)
        path.addLine(to: p2)
        return path
    }
}
