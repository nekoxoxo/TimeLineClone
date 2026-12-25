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

    // Live state
    @State private var displayedDate = Date()
    @State private var isArmed = false
    @State private var isWaitingToStart = false
    @State private var isRewinding = false
    @State private var showSettings = false
    @State private var showDebugGrid = false
    @State private var inputBuffer = ""
    @State private var elapsedSinceLastStep: TimeInterval = 0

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
                // 1. Background screenshot
                backgroundImage
                    .resizable()
                    .scaledToFill()
                    .ignoresSafeArea()

                // 2. Date header & fake clock (reads live Date when idle)
                LockScreenClockOverlay(
                    date: displayedDate,
                    use24HourFormat: use24HourFormat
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
                showDebugGrid: $showDebugGrid,
                onArmNow: {
                    armClockAhead(minutes: minutesAhead)
                    showSettings = false
                },
                onResetNow: {
                    resetToLiveTime()
                    showSettings = false
                }
            )
            .preferredColorScheme(.dark)
        }
        .onReceive(timer) { _ in
            let now = Date()

            // When idle (not armed, waiting, or rewinding), stay synced to real time
            if !isArmed && !isWaitingToStart && !isRewinding {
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
        // Dramatic ease-out over the final minutes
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
        // If already armed, any digit or GO tap starts the 5-second countdown to rewind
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
    var topOffset: CGFloat = 96
    var clockSize: CGFloat = 84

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

    var body: some View {
        VStack(spacing: 2) {
            Text(dateText)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .shadow(color: .black.opacity(0.22), radius: 3, y: 1)

            Text(timeText)
                .font(.system(size: clockSize, weight: .semibold))
                .monospacedDigit()
                .tracking(-1.5)
                .foregroundStyle(.white.opacity(0.94))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        }
        .padding(.top, topOffset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .allowsHitTesting(false)
    }
}

struct SettingsSheet: View {
    @Binding var minutesAhead: Int
    @Binding var startDelaySeconds: Double
    @Binding var speedPresetRaw: String
    @Binding var use24HourFormat: Bool
    @Binding var showDebugGrid: Bool
    let onArmNow: () -> Void
    let onResetNow: () -> Void

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Time Travel Setup")) {
                    Stepper("Minutes Ahead: \(minutesAhead) min", value: $minutesAhead, in: 1...180)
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

                Section(header: Text("Display & Calibration")) {
                    Toggle("24-Hour Format", isOn: $use24HourFormat)
                    Toggle("Show Debug Keypad Grid", isOn: $showDebugGrid)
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
