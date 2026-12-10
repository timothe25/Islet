import SwiftUI

/// Countdown ring. Redraws once per second, and only while the timer runs.
struct TimerRing: View {
    @ObservedObject var timer: TimerService
    var lineWidth: CGFloat
    var tint: Color = .orange

    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: timer.state != .running)) { context in
            let progress = timer.state == .running ? timer.progress(at: context.date) : timer.progress()
            ZStack {
                Circle()
                    .stroke(tint.opacity(0.22), lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: timer.state == .running ? 1 : 0.3), value: progress)
            }
            .opacity(timer.state == .paused ? 0.55 : 1)
            .animation(.easeInOut(duration: 0.25), value: timer.state)
        }
    }
}

/// Remaining time, with digits that roll as they count down.
struct TimerLabel: View {
    @ObservedObject var timer: TimerService
    var size: CGFloat
    var tint: Color = .orange

    var body: some View {
        TimelineView(.animation(minimumInterval: 1, paused: timer.state != .running)) { context in
            let remaining = timer.state == .running ? timer.remaining(at: context.date) : timer.remaining()
            Text(TimerService.format(remaining))
                .font(.system(size: size, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
                .contentTransition(.numericText(countsDown: true))
                .animation(.smooth(duration: 0.3), value: Int(remaining.rounded(.up)))
                .opacity(timer.state == .paused ? 0.55 : 1)
        }
    }
}

/// The "Minuteur" tab of the open island.
struct TimerView: View {
    @ObservedObject var timer: TimerService

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        HStack(alignment: .center, spacing: 28) {
            ZStack {
                TimerRing(timer: timer, lineWidth: 7)
                VStack(spacing: 2) {
                    if timer.isActive {
                        TimerLabel(timer: timer, size: 24, tint: .primary)
                            .transition(.islandContent(anchor: .center))
                    } else {
                        Text("0:00")
                            .font(.system(size: 24, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.primary.opacity(0.3))
                            .transition(.islandContent(anchor: .center))
                    }
                    Text(caption)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.45))
                        .contentTransition(.opacity)
                }
            }
            .frame(width: 118, height: 118)

            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    if timer.isActive {
                        PlayPauseButton(isPlaying: timer.state == .running, size: 16, frame: 34) {
                            withAnimation(.smooth(duration: 0.25)) {
                                timer.state == .running ? timer.pause() : timer.resume()
                            }
                        }
                        .islandGlass(Circle())
                        IslandIconButton(symbol: "xmark", size: 13, frame: 34, help: "Arrêter") {
                            withAnimation(.smooth(duration: 0.3)) { timer.cancel() }
                        }
                        .islandGlass(Circle())
                        .transition(.islandContent(anchor: .leading))
                    }
                    Button("+1 min") {
                        withAnimation(.smooth(duration: 0.3)) { timer.add(60) }
                    }
                    .buttonStyle(PillButtonStyle())
                }
                .frame(height: 34)

                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(TimerService.presets, id: \.self) { preset in
                        Button {
                            withAnimation(.smooth(duration: 0.3)) { timer.start(preset) }
                        } label: {
                            Text("\(Int(preset / 60)) min")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var caption: String {
        switch timer.state {
        case .idle: "Minuteur"
        case .running: "En cours"
        case .paused: "En pause"
        }
    }
}
