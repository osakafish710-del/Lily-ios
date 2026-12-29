// The system music-analysis reader that lived here needs a newer SDK than Xcode 26.6 ships,
// so it is removed for this backport. Automix keeps its singing/beat fallback: PlaybackEngine
// simply never sets `musicReader`, and the nil path is the one already exercised in tests.
