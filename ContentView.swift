import SwiftUI
import Combine
import UIKit

struct ContentView: View {
    enum SpeedPreset: String, CaseIterable, Identifiable {
        case dramatic = "Dramatic (Slow)"
        case balanced = "Balanced"
        case whip = "Whip (Fast)"

        var id: String { rawValue }

        var baseInterval: TimeInterval {
            switch self {
            case .dramatic: return 0.24
            case .balanced: return 0.13
            case .whip: return 0.06
            }
        }
    }

    // Persistent controls (saved on the phone between launches)
    @AppStorage("minutesAhead") private var minutesAhead: Int = 15
    @AppStorage("startDelaySeconds") private var startDelaySeconds: Double = 5.0
    @AppStorage("speedPresetRaw") private var speedPresetRaw: String = SpeedPreset.dramatic.rawValue
    @AppStorage("use24HourFormat") private var use24HourFormat: Bool = false

    // Clock appearance (tuned for iPhone 13 Pro)
    @AppStorage("clockSize") private var clockSize: Double = 98.0
    @AppStorage("clockTopOffset") private var clockTopOffset: Double = 104.0
    @AppStorage("dateSize") private var dateSize: Double = 19.0
    @AppStorage("dateOffsetX") private var dateOffsetX: Double = 0.0
    @AppStorage("dateOffsetY") private var dateOffsetY: Double = 0.0
    @AppStorage("useGlassEffect") private var useGlassEffect: Bool = true
    @AppStorage("glassOpacity") private var glassOpacity: Double = 0.72
    @AppStorage("enableMinuteDrag") private var enableMinuteDrag: Bool = true

    // Wallpaper adjustment controls
    @AppStorage("wallpaperScale") private var wallpaperScale: Double = 1.0
    @AppStorage("wallpaperOffsetX") private var wallpaperOffsetX: Double = 0.0
    @AppStorage("wallpaperOffsetY") private var wallpaperOffsetY: Double = 0.0
    @AppStorage("wallpaperBrightness") private var wallpaperBrightness: Double = 0.0

    // Live state
    @State private var displayedDate = Date()
    @State private var isArmed = false
    @State private var isWaitingToStart = false
    @State private var isRewinding = false
    @State private var showSettings = false
    @State private var showDebugGrid = false
    @State private var inputBuffer = ""
    @State private var elapsedSinceLastStep: TimeInterval = 0

    // Drag gesture state for minutes
    @State private var isDraggingMinutes = false
    @State private var dragStartDate: Date? = nil
    @State private var lastDragMinutesDelta: Int = 0

    // High-frequency tick timer for smooth ease-out pacing
    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    private var speedPreset: SpeedPreset {
        SpeedPreset(rawValue: speedPresetRaw) ?? .dramatic
    }

    private let keypadRows: [[KeypadKey]] = [
        [.digit("1"), .digit("2"), .digit("3")],
        [.digit("4"), .digit("5"), .digit("6")],
        [.digit("7"), .digit("8"), .digit("9")],
        [.clear, .digit("0"), .go]
    ]

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                // 1. True edge-to-edge Background Screenshot
                backgroundImage
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(wallpaperScale)
                    .offset(x: wallpaperOffsetX, y: wallpaperOffsetY)
                    .brightness(wallpaperBrightness)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()

                // 2. Date header & resizable glass clock (with optional drag-to-scrub minutes)
                LockScreenClockOverlay(
                    date: displayedDate,
                    use24HourFormat: use24HourFormat,
                    topOffset: clockTopOffset,
                    dateSize: dateSize,
                    dateOffsetX: dateOffsetX,
                    dateOffsetY: dateOffsetY,
                    clockSize: clockSize,
                    useGlassEffect: useGlassEffect,
                    glassOpacity: glassOpacity
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { value in
                            guard enableMinuteDrag, !isRewinding, !isWaitingToStart else { return }
                            if !isDraggingMinutes {
                                isDraggingMinutes = true
                                dragStartDate = displayedDate
                                lastDragMinutesDelta = 0
                            }
                            let deltaMinutes = Int((value.translation.width / 12.0).rounded())
                            if deltaMinutes != lastDragMinutesDelta, let base = dragStartDate {
                                lastDragMinutesDelta = deltaMinutes
                                let updated = Calendar.current.date(byAdding: .minute, value: deltaMinutes, to: base) ?? base
                                displayedDate = updated
                                let offsetFromNow = Int((updated.timeIntervalSince(Date()) / 60.0).rounded())
                                if offsetFromNow > 0 {
                                    minutesAhead = min(180, offsetFromNow)
                                    isArmed = true
                                } else {
                                    isArmed = false
                                }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                        }
                        .onEnded { _ in
                            isDraggingMinutes = false
                            dragStartDate = nil
                            lastDragMinutesDelta = 0
                        }
                )

                // 3. Secret long-press zone in top-left corner to open Controls
                VStack {
                    HStack {
                        Color.clear
                            .contentShape(Rectangle())
                            .frame(width: 110, height: 100)
                            .onLongPressGesture(minimumDuration: 0.8) {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                showSettings = true
                            }
                        Spacer()
                    }
                    Spacer()
                }
                .ignoresSafeArea()

                // 4. Invisible 3x4 keypad grid (bottom ~58% of screen)
                VStack(spacing: 0) {
                    Spacer().frame(height: proxy.size.height * 0.42)

                    VStack(spacing: 0) {
                        ForEach(Array(keypadRows.enumerated()), id: \.offset) { _, row in
                            HStack(spacing: 0) {
                                ForEach(row) { key in
                                    Button {
                                        handleKeyPress(key)
                                    } label: {
                                        ZStack {
                                            Color.clear.contentShape(Rectangle())
                                            if showDebugGrid {
                                                Rectangle()
                                                    .stroke(Color.white.opacity(0.35), lineWidth: 1)
                                                    .overlay(
                                                        Text(key.debugLabel)
                                                            .font(.caption.bold())
                                                            .foregroundColor(.white)
                                                    )
                                            }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .ignoresSafeArea()
            }
        }
        .ignoresSafeArea()
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            displayedDate = Date()
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet(
                minutesAhead: $minutesAhead,
                startDelaySeconds: $startDelaySeconds,
                speedPresetRaw: $speedPresetRaw,
                use24HourFormat: $use24HourFormat,
                clockSize: $clockSize,
                clockTopOffset: $clockTopOffset,
                dateSize: $dateSize,
                dateOffsetX: $dateOffsetX,
                dateOffsetY: $dateOffsetY,
                useGlassEffect: $useGlassEffect,
                glassOpacity: $glassOpacity,
                enableMinuteDrag: $enableMinuteDrag,
                wallpaperScale: $wallpaperScale,
                wallpaperOffsetX: $wallpaperOffsetX,
                wallpaperOffsetY: $wallpaperOffsetY,
                wallpaperBrightness: $wallpaperBrightness,
                showDebugGrid: $showDebugGrid,
                onArmNow: {
                    armClockAhead(minutes: minutesAhead)
                    showSettings = false
                },
                onResetNow: {
                    resetToLiveTime()
                    showSettings = false
                },
                onResetDateAlignment: {
                    dateSize = 19.0
                    dateOffsetX = 0.0
                    dateOffsetY = 0.0
                },
                onResetWallpaper: {
                    wallpaperScale = 1.0
                    wallpaperOffsetX = 0.0
                    wallpaperOffsetY = 0.0
                    wallpaperBrightness = 0.0
                }
            )
            .preferredColorScheme(.dark)
        }
        .onReceive(timer) { _ in
            let now = Date()

            // When idle (not armed, waiting, rewinding, or dragging), stay synced to real time
            if !isArmed && !isWaitingToStart && !isRewinding && !isDraggingMinutes {
                displayedDate = now
                return
            }

            guard isRewinding else { return }

            let remainingMinutes = max(0, Int(ceil(displayedDate.timeIntervalSince(now) / 60.0)))
            let interval = currentStepInterval(remainingMinutes: remainingMinutes)

            elapsedSinceLastStep += 0.05
            guard elapsedSinceLastStep >= interval else { return }
            elapsedSinceLastStep = 0

            stepBackwardTowardNow(now: now)
        }
    }

    private var backgroundImage: Image {
        if let path = Bundle.main.path(forResource: "lockscreen_bg", ofType: "png"),
           let uiImage = UIImage(contentsOfFile: path) {
            return Image(uiImage: uiImage)
        }
        return Image("lockscreen_bg")
    }

    private func currentStepInterval(remainingMinutes: Int) -> TimeInterval {
        let base = speedPreset.baseInterval
        if remainingMinutes <= 1 { return base * 3.0 }
        if remainingMinutes <= 3 { return base * 2.1 }
        if remainingMinutes <= 6 { return base * 1.45 }
        return base
    }

    private func armClockAhead(minutes: Int) {
        let clamped = max(1, min(180, minutes))
        minutesAhead = clamped
        isRewinding = false
        isWaitingToStart = false
        isArmed = true
        elapsedSinceLastStep = 0
        displayedDate = Calendar.current.date(byAdding: .minute, value: clamped, to: Date()) ?? Date()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func startDelayedRewind() {
        guard isArmed, !isWaitingToStart, !isRewinding else { return }
        isWaitingToStart = true
        elapsedSinceLastStep = 0
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()

        let delay = max(0, startDelaySeconds)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard isWaitingToStart else { return }
            isWaitingToStart = false
            isRewinding = true
        }
    }

    private func stepBackwardTowardNow(now: Date) {
        if displayedDate <= now {
            displayedDate = now
            isRewinding = false
            isArmed = false
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            return
        }

        let next = Calendar.current.date(byAdding: .minute, value: -1, to: displayedDate) ?? now
        if next <= now {
            displayedDate = now
            isRewinding = false
            isArmed = false
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        } else {
            displayedDate = next
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    private func resetToLiveTime() {
        inputBuffer = ""
        isArmed = false
        isWaitingToStart = false
        isRewinding = false
        elapsedSinceLastStep = 0
        displayedDate = Date()
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func handleKeyPress(_ key: KeypadKey) {
        if isArmed && !isWaitingToStart && !isRewinding {
            if case .clear = key {
                resetToLiveTime()
            } else {
                startDelayedRewind()
            }
            return
        }

        switch key {
        case .digit(let value):
            guard !isRewinding, !isWaitingToStart, inputBuffer.count < 3 else { return }
            inputBuffer.append(value)
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()

        case .clear:
            resetToLiveTime()

        case .go:
            guard !isRewinding, !isWaitingToStart else { return }
            let typedMinutes = Int(inputBuffer) ?? minutesAhead
            inputBuffer = ""
            armClockAhead(minutes: typedMinutes)
            startDelayedRewind()
        }
    }
}

struct LockScreenClockOverlay: View {
    let date: Date
    let use24HourFormat: Bool
    var topOffset: CGFloat = 104
    var dateSize: CGFloat = 19
    var dateOffsetX: CGFloat = 0
    var dateOffsetY: CGFloat = 0
    var clockSize: CGFloat = 98
    var useGlassEffect: Bool = true
    var glassOpacity: Double = 0.72

    private var dateText: String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateFormat = "EEE d MMM"
        return formatter.string(from: date)
    }

    private var timeText: String {
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateFormat = use24HourFormat ? "HH:mm" : "h:mm"
        return formatter.string(from: date)
    }

    private var clockFont: Font {
        .system(size: clockSize, weight: .semibold, design: .rounded)
    }

    var body: some View {
        VStack(spacing: 2) {
            Text(dateText)
                .font(.system(size: dateSize, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.92))
                .shadow(color: .black.opacity(0.24), radius: 3, y: 1)
                .offset(x: dateOffsetX, y: dateOffsetY)
                .frame(maxWidth: .infinity, alignment: .center)

            Group {
                if useGlassEffect {
                    Text(timeText)
                        .font(clockFont)
                        .monospacedDigit()
                        .tracking(-2.0)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(min(1.0, glassOpacity + 0.22)),
                                    Color.white.opacity(glassOpacity * 0.65),
                                    Color.white.opacity(glassOpacity * 0.85)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .blendMode(.plusLighter)
                        .background(
                            Text(timeText)
                                .font(clockFont)
                                .monospacedDigit()
                                .tracking(-2.0)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(Color.white.opacity(glassOpacity * 0.25))
                                .blur(radius: 4)
                                .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                        )
                        .overlay(
                            Text(timeText)
                                .font(clockFont)
                                .monospacedDigit()
                                .tracking(-2.0)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(Color.white.opacity(0.28))
                                .shadow(color: .white.opacity(0.45), radius: 0.8, y: -0.8)
                                .allowsHitTesting(false)
                        )
                } else {
                    Text(timeText)
                        .font(clockFont)
                        .monospacedDigit()
                        .tracking(-2.0)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.95))
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.top, topOffset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct SettingsSheet: View {
    @Binding var minutesAhead: Int
    @Binding var startDelaySeconds: Double
    @Binding var speedPresetRaw: String
    @Binding var use24HourFormat: Bool
    @Binding var clockSize: Double
    @Binding var clockTopOffset: Double
    @Binding var dateSize: Double
    @Binding var dateOffsetX: Double
    @Binding var dateOffsetY: Double
    @Binding var useGlassEffect: Bool
    @Binding var glassOpacity: Double
    @Binding var enableMinuteDrag: Bool
    @Binding var wallpaperScale: Double
    @Binding var wallpaperOffsetX: Double
    @Binding var wallpaperOffsetY: Double
    @Binding var wallpaperBrightness: Double
    @Binding var showDebugGrid: Bool
    let onArmNow: () -> Void
    let onResetNow: () -> Void
    let onResetDateAlignment: () -> Void
    let onResetWallpaper: () -> Void

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Time Travel Setup")) {
                    Stepper("Minutes Ahead: \(minutesAhead) min", value: $minutesAhead, in: 1...180)
                    Toggle("Drag Clock to Adjust Minutes", isOn: $enableMinuteDrag)
                    VStack(alignment: .leading) {
                        Text("Delay After Tap: \(Int(startDelaySeconds)) sec")
                        Slider(value: $startDelaySeconds, in: 0...15, step: 1)
                    }
                    Picker("Rewind Speed", selection: $speedPresetRaw) {
                        ForEach(ContentView.SpeedPreset.allCases) { preset in
                            Text(preset.rawValue).tag(preset.rawValue)
                        }
                    }
                }

                Section(header: Text("Clock Size & Glass Style")) {
                    VStack(alignment: .leading) {
                        Text("Clock Size: \(Int(clockSize)) pt")
                        Slider(value: $clockSize, in: 70...150, step: 1)
                    }
                    VStack(alignment: .leading) {
                        Text("Top Position: \(Int(clockTopOffset)) pt")
                        Slider(value: $clockTopOffset, in: 60...200, step: 2)
                    }
                    VStack(alignment: .leading) {
                        Text("Date Size: \(Int(dateSize)) pt")
                        Slider(value: $dateSize, in: 12...36, step: 1)
                    }
                    VStack(alignment: .leading) {
                        Text("Date X Offset: \(Int(dateOffsetX)) pt")
                        Slider(value: $dateOffsetX, in: -60...60, step: 1)
                    }
                    VStack(alignment: .leading) {
                        Text("Date Y Offset: \(Int(dateOffsetY)) pt")
                        Slider(value: $dateOffsetY, in: -60...60, step: 1)
                    }
                    Button("Reset Date Alignment") {
                        onResetDateAlignment()
                    }
                    Toggle("Glass Effect", isOn: $useGlassEffect)
                    if useGlassEffect {
                        VStack(alignment: .leading) {
                            Text("Glass Density: \(Int(glassOpacity * 100))%")
                            Slider(value: $glassOpacity, in: 0.25...1.0, step: 0.05)
                        }
                    }
                    Toggle("24-Hour Format", isOn: $use24HourFormat)
                    Toggle("Show Debug Keypad Grid", isOn: $showDebugGrid)
                }

                Section(header: Text("Wallpaper Adjustment")) {
                    VStack(alignment: .leading) {
                        Text("Zoom: \(Int(wallpaperScale * 100))%")
                        Slider(value: $wallpaperScale, in: 0.8...1.8, step: 0.02)
                    }
                    VStack(alignment: .leading) {
                        Text("Horizontal Shift (X): \(Int(wallpaperOffsetX)) pt")
                        Slider(value: $wallpaperOffsetX, in: -120...120, step: 1)
                    }
                    VStack(alignment: .leading) {
                        Text("Vertical Shift (Y): \(Int(wallpaperOffsetY)) pt")
                        Slider(value: $wallpaperOffsetY, in: -180...180, step: 1)
                    }
                    VStack(alignment: .leading) {
                        Text("Brightness: \(String(format: "%.2f", wallpaperBrightness))")
                        Slider(value: $wallpaperBrightness, in: -0.4...0.4, step: 0.02)
                    }
                    Button("Reset Wallpaper Position") {
                        onResetWallpaper()
                    }
                }

                Section {
                    Button {
                        onArmNow()
                    } label: {
                        HStack {
                            Spacer()
                            Text("Arm Clock (+\(minutesAhead) min)")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }

                    Button(role: .destructive) {
                        onResetNow()
                    } label: {
                        HStack {
                            Spacer()
                            Text("Reset to Real Time")
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle("Trick Controls")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private enum KeypadKey: Identifiable {
    case digit(String), clear, go
    var id: String {
        switch self {
        case .digit(let d): return "d_\(d)"
        case .clear: return "clear"
        case .go: return "go"
        }
    }
    var debugLabel: String {
        switch self {
        case .digit(let d): return d
        case .clear: return "CLR"
        case .go: return "GO"
        }
    }
}
