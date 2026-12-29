import Testing
@testable import YTMAudio

struct MusicSamplesTests {
    @Test(arguments: [
        (8_000, 44_100.0), (22_050, 22_050), (44_100, 44_100), (48_000, 48_000), (96_000, 44_100), (384_000, 44_100),
    ])
    func trimsBothChannelsAtTheSameSourceFrame(rate: Int, readAt: Double) throws {
        let samples = try #require(MusicSamples(rate: Double(rate), frames: 2 * rate, stereo: true))
        let piece = 1_001
        var scratch = [Float](repeating: 0, count: piece)
        scratch.withUnsafeMutableBufferPointer { buffer in
            guard let mix = buffer.baseAddress else { return }
            Fixtures.feed([Float](repeating: 0.625, count: 2 * rate), piece: piece) { left, count in
                mix.update(repeating: 0.25, count: count)
                samples.add(mix, count: count)
                samples.addSide(left: left, replacingMono: mix, count: count)
            }
        }
        let audio = try #require(samples.finish(frames: rate))
        let side = try #require(audio.side)
        #expect(audio.rate == readAt)
        try #require(audio.mono.count == Int(audio.rate) && side.count == audio.mono.count)
        let middle = audio.mono.count / 2
        #expect(abs(audio.mono[middle] + side[middle] - 0.625) < 0.001)
        #expect(abs(audio.mono[middle] - side[middle] + 0.125) < 0.001)
    }

    @Test(arguments: [44_099, 44_101, 44_117, 1_322_997])
    func acceptsOddFrameCountsAtTheEventModelsRate(count: Int) throws {
        let expected = Int((Double(count) * 16_000 / 44_100).rounded())
        let channel = try #require(MusicSamples.Channel(from: 44_100, to: 16_000, capacity: expected))
        Fixtures.feed([Float](repeating: 0.25, count: count), piece: 8_192) { channel.add($0, count: $1) }
        let result = try #require(channel.finish(limit: expected))
        #expect((expected - 1...expected).contains(result.count))
    }

    @Test(arguments: [8_000.0, 44_100.0, 96_000.0])
    func alignsResampledOnsetsInNativeFrames(nativeRate: Double) async throws {
        let audio = VocalAudio(mono: clicks(120, seconds: 12, rate: 44_100), side: nil, rate: 44_100)
        let meter = await audio.meter()
        let seed = Automix.Beats(period: nativeRate / 2, first: 0.15 * nativeRate, downbeat: 1.15 * nativeRate)
        let grid = try #require(meter.beats(frames: meter.frames, seed: seed, seedRate: nativeRate))
        #expect(abs(grid.first / nativeRate - 0.125) < 0.01)
        #expect(grid.period == seed.period)
        let downbeat = try #require(grid.downbeat)
        #expect(abs((downbeat - grid.first) / nativeRate - 1) < 0.0001)
    }

    @Test func recoversLocalPhaseCancellationWithoutChangingStereo() {
        let left = [Float](repeating: 0.5, count: 1_024)
        let silence = [Float](repeating: 0, count: left.count)
        let audio = VocalAudio(mono: left + silence, side: silence + left, rate: 48_000)
        #expect(audio.detectionMix == left + left)
        #expect(audio.mono == left + silence && audio.side == silence + left)
    }

    @Test func rejectsNonFiniteModelInputs() {
        #expect(!MusicReading.valid([0, .infinity]))
        #expect(!MusicReading.valid([.nan, 0]))
        #expect(!MusicReading.valid([]))
        #expect(MusicReading.valid([0.2, -0.5]))
    }

    @Test func boundsTheWindowAndKeepsMonoWhenTheSideIsIncomplete() throws {
        #expect(MusicSamples(rate: .nan, frames: 1) == nil)
        #expect(MusicSamples(rate: 48_000, frames: 35 * 48_000, stereo: true) == nil)
        let samples = try #require(MusicSamples(rate: 48_000, frames: 4, stereo: true))
        var mix: [Float] = [1, 2, 3, 4, 5]
        let left: [Float] = [1, 1, 1]
        samples.add(mix, count: mix.count)
        samples.addSide(left: left, replacingMono: &mix, count: left.count)
        #expect(samples.finish(frames: .max) == nil)
        let audio = try #require(samples.finish(frames: 4))
        #expect(audio.mono == [1, 2, 3, 4] && audio.side == nil)
    }
}
