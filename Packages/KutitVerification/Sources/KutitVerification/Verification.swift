// The four states of docs/BIT_PERFECT_VERIFICATION.md. Pure: missing information never upgrades a state.

public enum VerificationState: String, Sendable {
    case bitPerfectVerified = "Bit-perfect Verified"
    case originalPCMPreserved = "Original PCM Preserved"
    case systemAudioProcessing = "System Audio Processing"
    case unknown = "Unknown / Not Verified"
}

public enum OutputRoute: Sendable {
    case usb, builtInSpeaker, wired, bluetooth, airPlay, unknown
}

public struct PlaybackEvidence: Sendable {
    public var isLossless: Bool?
    /// Integer bit depth of the source; nil if unknown or floating point.
    public var sourceIntegerBits: Int?
    public var sourceSampleRate: Double?
    /// Rate read back from the system, never the requested one.
    public var outputSampleRate: Double?
    public var route: OutputRoute
    public var volume: Float?
    public var appAppliesDSP: Bool
    public var hadPlaybackFault: Bool
    /// An external measurement exists for this exact device, OS, engine, DAC and format.
    public var hasMeasuredProfile: Bool

    public init(isLossless: Bool? = nil, sourceIntegerBits: Int? = nil, sourceSampleRate: Double? = nil,
                outputSampleRate: Double? = nil, route: OutputRoute = .unknown, volume: Float? = nil,
                appAppliesDSP: Bool = false, hadPlaybackFault: Bool = false, hasMeasuredProfile: Bool = false) {
        self.isLossless = isLossless
        self.sourceIntegerBits = sourceIntegerBits
        self.sourceSampleRate = sourceSampleRate
        self.outputSampleRate = outputSampleRate
        self.route = route
        self.volume = volume
        self.appAppliesDSP = appAppliesDSP
        self.hadPlaybackFault = hadPlaybackFault
        self.hasMeasuredProfile = hasMeasuredProfile
    }
}

public enum VerificationEvaluator {
    public static func evaluate(_ e: PlaybackEvidence) -> VerificationState {
        // Evidence that something changes the samples.
        let rateMismatch = e.sourceSampleRate != nil && e.outputSampleRate != nil
            && e.sourceSampleRate != e.outputSampleRate
        let processingRoute = [.bluetooth, .airPlay, .builtInSpeaker].contains(e.route)
        if rateMismatch || processingRoute || e.isLossless == false || e.appAppliesDSP
            || (e.sourceIntegerBits ?? 0) > 24 {
            return .systemAudioProcessing
        }
        guard e.route == .usb, e.isLossless == true, e.sourceIntegerBits != nil,
              e.sourceSampleRate != nil, e.outputSampleRate != nil,
              e.volume == 1.0, !e.hadPlaybackFault else { return .unknown }
        return e.hasMeasuredProfile ? .bitPerfectVerified : .originalPCMPreserved
    }
}
