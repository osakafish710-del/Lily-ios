import SwiftUI
import UIKit
import YTMCore

/// Polled four times a second, a drag seeks only once let go
struct Scrubber: View {
    var inScrollView = false

    @Environment(AppModel.self) private var app
    @State private var showsFileInfo = false

    var body: some View {
        let player = app.player
        let length = player.shownLength
        let total = Formatting.duration(Int(length))
        let chapters = player.current?.isEpisode == true ? player.markers?.chapters ?? [] : []
        let segments = player.segments
        // Inside the bar only, skipping allocations when a song has neither chapters nor segments
        let marks: [Double] = if length > 0, !chapters.isEmpty || !segments.isEmpty {
            (chapters.map(\.start) + segments.flatMap { [$0.start, $0.end] })
                .map { $0 / length }
                .filter { $0 > 0 && $0 < 1 }
                .sorted()
        } else {
            []
        }
        // A start alone shows as one tick
        let span = player.loop ?? player.loopStart.map { $0...$0 }
        let loop = length > 0 ? span.map { min($0.lowerBound / length, 1)...min($0.upperBound / length, 1) } : nil
        ScrubberPlayhead(
            length: length, total: total, chapters: chapters, segments: segments, marks: marks, loop: loop,
            inScrollView: inScrollView, showsFileInfo: $showsFileInfo
        )
        .sheet(isPresented: $showsFileInfo) {
            StatsForNerdsSheet().sheetTheme(app.theme)
        }
        // Down to the top of the track, as its translucency would show an overlap
        .background(alignment: .top) {
            ReplayCurveView().frame(height: (BarSlider.touchHeight - BarSlider.barHeight) / 2)
        }
    }
}

/// Holds the 120 Hz drag state apart so scrubbing never recomputes marks or redraws the replay curve
private struct ScrubberPlayhead: View {
    let length: Double
    let total: String
    let chapters: [Chapter]
    let segments: [SkipSegment]
    let marks: [Double]
    let loop: ClosedRange<Double>?
    let inScrollView: Bool
    @Binding var showsFileInfo: Bool

    @Environment(AppModel.self) private var app
    /// Where the bar is being dragged to, as a fraction of the song
    @State private var scrubbing: Double?
    /// The Jam's song when the drag began, as the host can change it before the bar is let go
    @State private var scrubbedEntry: UInt32?

    var body: some View {
        let player = app.player
        let totalSeconds = Int(length)
        Playhead(interval: 0.25, held: scrubbing != nil, showsBuffer: true) { time in
            let position = scrubbing.map { $0 * length } ?? time
            let playedSeconds = Int(position)
            let skipped = segments.first { $0.start <= position && position < $0.end }.map { String(localized: $0.category.name) }
            let chapter = skipped ?? chapters.index(at: position).map { chapters[$0].title }
            // Skip per-frame localised bundle lookups during a touch drag unless VoiceOver is active
            let valueText: String? = if scrubbing == nil || UIAccessibility.isVoiceOverRunning {
                valueLabel(played: Formatting.duration(playedSeconds), chapter: chapter)
            } else {
                nil
            }
            VStack(spacing: 0) {
                BarSlider(
                    value: length > 0 ? position / length : 0,
                    buffered: player.bufferedFraction,
                    marks: marks,
                    valueText: valueText,
                    loop: loop,
                    // 5 s a swipe whatever the length, the bar's off at 0
                    step: length > 0 ? 5 / length : 0.05,
                    inScrollView: inScrollView,
                    barHeight: 2.5,
                    knobAlways: true,
                    cancelled: { scrubbing = nil },
                    changed: { fraction in
                        if scrubbing == nil { scrubbedEntry = player.jam?.entryID }
                        scrubbing = fraction
                    }
                ) { fraction in
                    // VoiceOver commits with no drag
                    if scrubbing == nil || scrubbedEntry == player.jam?.entryID { player.seek(to: fraction * length) }
                    scrubbing = nil
                }
                .disabled(length <= 0)
                .accessibilityLabel("Position")
                ScrubberTimeRow(
                    playedSeconds: playedSeconds, totalSeconds: totalSeconds, total: total, chapter: chapter,
                    showsFileInfo: $showsFileInfo
                )
            }
        }
    }

    private func valueLabel(played: String, chapter: String?) -> String {
        chapter.map { String(localized: "\(played) of \(total), \($0)") } ?? String(localized: "\(played) of \(total)")
    }
}

/// The times at either end and Hibiki's HD badge in the middle, opening the file's details. A chapter
/// or skipped part's name takes the middle while it lasts.
private struct ScrubberTimeRow: View {
    let playedSeconds: Int
    let totalSeconds: Int
    let total: String
    let chapter: String?
    @Binding var showsFileInfo: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.theme) private var theme

    var body: some View {
        HStack {
            Text(Formatting.duration(playedSeconds)).monospacedDigit()
                .accessibilityHidden(true)
            if let chapter {
                Text(chapter)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            } else {
                Spacer()
                if app.player.stream != nil {
                    Button { showsFileInfo = true } label: {
                        Text(verbatim: "HD")
                            .scaledFont(11, weight: .bold)
                            .tracking(0.5)
                            .foregroundStyle(theme.textSecondary)
                            .padding(.horizontal, 8)
                            .frame(height: 22)
                            .overlay(Capsule().strokeBorder(theme.ink.opacity(0.35), lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(PressScale(scale: 0.92))
                    .accessibilityLabel("File info")
                }
                Spacer()
            }
            EndTimeLabel(remainingSeconds: totalSeconds - playedSeconds, total: total)
                .accessibilityHidden(true)
        }
        .scaledFont(12)
        .foregroundStyle(theme.textSecondary)
    }
}

/// Isolated so tapping remaining time never redraws the slider
private struct EndTimeLabel: View {
    let remainingSeconds: Int
    let total: String

    @Environment(AppModel.self) private var app

    var body: some View {
        // Whole seconds of each, so played and left add up to the length
        Text(app.showsTimeRemaining ? "-" + Formatting.duration(remainingSeconds) : total)
            .monospacedDigit()
            // A bigger target out to the left and below only, as above is the slider's, the layout kept
            .padding(.leading, 24).padding(.bottom, 12)
            .contentShape(Rectangle())
            .onTapGesture { app.settings.value.showsTimeRemaining.toggle() }
            .padding(.leading, -24).padding(.bottom, -12)
    }
}
