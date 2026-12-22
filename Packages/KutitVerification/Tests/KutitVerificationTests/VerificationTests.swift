import Testing
@testable import KutitVerification

private let good = PlaybackEvidence(isLossless: true, sourceIntegerBits: 24, sourceSampleRate: 96_000,
                                    outputSampleRate: 96_000, route: .usb, volume: 1.0)

private func state(_ change: (inout PlaybackEvidence) -> Void) -> VerificationState {
    var evidence = good
    change(&evidence)
    return VerificationEvaluator.evaluate(evidence)
}

@Test func matchingRateAloneNeverMeansVerified() {
    #expect(state { _ in } == .originalPCMPreserved)
    #expect(state { $0.hasMeasuredProfile = true } == .bitPerfectVerified)
}

@Test func knownAlterationsAreReported() {
    #expect(state { $0.outputSampleRate = 48_000 } == .systemAudioProcessing)
    #expect(state { $0.route = .bluetooth } == .systemAudioProcessing)
    #expect(state { $0.route = .builtInSpeaker } == .systemAudioProcessing)
    #expect(state { $0.isLossless = false } == .systemAudioProcessing)
    #expect(state { $0.sourceIntegerBits = 32 } == .systemAudioProcessing)
    #expect(state { $0.appAppliesDSP = true; $0.hasMeasuredProfile = true } == .systemAudioProcessing)
}

@Test func missingInformationIsUnknown() {
    #expect(state { $0.outputSampleRate = nil } == .unknown)
    #expect(state { $0.volume = 0.5 } == .unknown)
    #expect(state { $0.volume = nil; $0.hasMeasuredProfile = true } == .unknown)
    #expect(state { $0.hadPlaybackFault = true } == .unknown)
    #expect(VerificationEvaluator.evaluate(PlaybackEvidence()) == .unknown)
}
