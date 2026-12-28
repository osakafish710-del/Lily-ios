import AVFoundation
import SwiftUI
import YTMCore

struct SoundSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        SettingRow(
            label: "Normalise volume", detail: Self.normaliseDetail(settings.value.normalise), detailRoom: Self.normaliseRoom,
            stacked: true, keywords: "loudness level normalize"
        ) {
            ChoicePills(choices: Self.normaliseChoices, selection: $settings.value.normalise)
        }
        SettingRow(label: "Equaliser", detail: EqualiserScreen.summary(settings.value), keywords: "EQ equalizer bass treble") {
            PillLink(title: "Adjust", page: .equaliser)
        }
        HeadphoneCorrectionRow()
        SettingRow(label: "Reverb", detail: "Plays the music as if in a room, a hall or a cathedral.") {
            ChoiceMenu(label: "Reverb", choices: Self.reverbChoices, selection: $settings.value.reverb)
        }
        if settings.value.reverb != .off {
            DraftSliderRow(
                label: "Reverb mix", setting: \.settings.value.reverbMix, heard: \.audio.reverbMix,
                text: { Double($0).formatted(.percent.precision(.fractionLength(0))) },
                position: { Double($0) },
                // Whole percents, as for the balance
                quantised: { (Float($0) * 100).rounded() / 100 }
            )
        }
        SettingSection(title: "Stereo") {
            DraftSliderRow(
                label: "Balance", keywords: "left right pan", setting: \.settings.value.balance, heard: \.audio.balance,
                text: Self.balanceDetail, position: { Double($0 + 1) / 2 }, quantised: Self.quantisedBalance
            )
            ToggleRow(
                label: "Wide stereo", detail: "Spreads the sound further out to each side, keeping the bass centred.",
                isOn: $settings.value.widen
            )
            SettingRow(label: "Crossfeed", detail: "For headphones: blends a little of each side into the other, as speakers do.") {
                ChoiceMenu(label: "Crossfeed", choices: Self.crossfeedChoices, selection: $settings.value.crossfeed)
            }
            ToggleRow(label: "Mono", detail: "Both sides in each ear, for listening with one earbud.", isOn: $settings.value.mono)
        }
        SettingSection(title: "Hibiki") {
            SettingRow(
                label: "Upsampling",
                detail: "Asks the output for this sample rate. The built-in speaker and Bluetooth can't run at 192 kHz, so the actual rate below is what the hardware settled on; a wired DAC is needed for the full rate.",
                stacked: true, keywords: "sample rate kHz DAC hi-res"
            ) {
                ChoicePills(choices: Self.upsamplingChoices, selection: $settings.value.upsampling)
            }
            ToggleRow(
                label: "Bit-perfect",
                detail: "Plays each track at its own sample rate with normalisation, the equaliser, stereo effects, reverb, crossfade and Automix off and the speed at 1×. Upsampling is ignored while this is on. It can't hold over the built-in speaker or Bluetooth; use a wired DAC.",
                keywords: "bit perfect DAC sample rate",
                isOn: $settings.value.bitPerfect
            )
            ActualOutputRateRow()
        }
    }

    static func balanceDetail(_ balance: Float) -> String {
        guard balance != 0 else { return String(localized: "Centre") }
        let percent = Double(abs(balance)).formatted(.percent.precision(.fractionLength(0)))
        return balance < 0 ? String(localized: "Left \(percent)") : String(localized: "Right \(percent)")
    }

    /// Whole percents, snapping to centre near the middle
    private static func quantisedBalance(_ fraction: Double) -> Float {
        let balance = ((Float(fraction) * 2 - 1) * 100).rounded() / 100
        return abs(balance) < 0.05 ? 0 : balance
    }

    private static let normaliseChoices = SettingChoices<Normalise>([(.off, "Off"), (.quiet, "Quiet"), (.normal, "Normal")])
    private static let upsamplingChoices = SettingChoices<Upsampling>([(.off, "Off"), (.khz48, "48 kHz"), (.khz96, "96 kHz"), (.khz192, "192 kHz")])
    private static let reverbChoices: [(value: Reverb, title: LocalizedStringResource)] = Reverb.allCases.map { ($0, "\($0.name)") }
    private static let crossfeedChoices: [(value: Crossfeed, title: LocalizedStringResource)] = Crossfeed.allCases.map { ($0, "\($0.name)") }

    /// Longest in this language, keeps the row's height
    private static let normaliseRoom = Normalise.allCases.map { normaliseDetail($0) }.max {
        String(localized: $0).count < String(localized: $1).count
    }

    private static func normaliseDetail(_ normalise: Normalise) -> LocalizedStringResource {
        switch normalise {
        case .off: "Plays every track as it was mastered, leaving loud ones loud and quiet ones quiet."
        case .quiet: "Plays every track at a similar loudness, a little quieter than Normal."
        case .normal: "Plays every track at a similar loudness, turning quiet ones up and loud ones down."
        }
    }
}

/// Own view, so connecting or unplugging headphones redraws only this row
private struct HeadphoneCorrectionRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SettingRow(
            label: "Headphone correction",
            detail: HeadphoneScreen.summary(app.settings.value, on: app.player.output),
            keywords: "AutoEq earphones"
        ) {
            PillLink(title: "Choose", page: .headphones)
        }
    }
}

/// The session's actual rate, read back rather than the rate asked for, as the hardware may cap it
/// lower, over the built-in speaker and Bluetooth especially. Read afresh while the row is on screen,
/// so changing the rate above, or the output, is seen to land or not.
private struct ActualOutputRateRow: View {
    @State private var rate = AVAudioSession.sharedInstance().sampleRate

    var body: some View {
        SettingRow(label: "Actual output rate", detail: "\(Self.detail(rate))", keywords: "sample rate output kHz DAC") {
            EmptyView()
        }
        .task {
            while !Task.isCancelled {
                let actual = AVAudioSession.sharedInstance().sampleRate
                if actual != rate { rate = actual }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private static func detail(_ rate: Double) -> String {
        guard rate > 0 else { return "—" }
        return String(localized: "\((rate / 1_000).formatted(.number.precision(.fractionLength(0...1)))) kHz")
    }
}

/// Own view with a drag draft, so sliding sends straight to audio and saves to Settings once let go
private struct DraftSliderRow: View {
    let label: LocalizedStringResource
    var keywords: LocalizedStringResource?
    let setting: ReferenceWritableKeyPath<AppModel, Float>
    let heard: ReferenceWritableKeyPath<AppModel, Float>
    let text: (Float) -> String
    /// Where a value sits on the bar, from 0 to 1
    let position: (Float) -> Double
    let quantised: (Double) -> Float

    @Environment(AppModel.self) private var app
    @State private var draft: Float?

    var body: some View {
        let value = draft ?? app[keyPath: setting]
        let valueText = text(value)
        SettingRow(label: label, detail: "\(valueText)", keywords: keywords) {
            BarSlider(value: position(value), valueText: valueText, changed: preview, committed: commit)
                .frame(width: 160)
                .accessibilityLabel(Text(plain: label))
        }
        .onDisappear { flushDraft() }
    }

    private func preview(_ fraction: Double) {
        let value = quantised(fraction)
        guard (draft ?? app[keyPath: setting]) != value else { return }
        draft = value
        app[keyPath: heard] = value
    }

    private func commit(_ fraction: Double) {
        let value = quantised(fraction)
        draft = nil
        app[keyPath: heard] = value
        if app[keyPath: setting] != value { app[keyPath: setting] = value }
    }

    private func flushDraft() {
        guard let pending = draft else { return }
        draft = nil
        if app[keyPath: setting] != pending { app[keyPath: setting] = pending }
    }
}
