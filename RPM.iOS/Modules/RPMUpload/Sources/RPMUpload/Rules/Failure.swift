import Foundation

/// Whether a failure is one the same bytes would meet again. The words are FFmpeg's, and the rule is
/// the desktop's CloudFailure.Classify, as the web has it.
public enum Failure {
    /// The strings key of the reason, and whether to give up on the track. Anything not recognised is
    /// not permanent: giving up wrongly loses a track, retrying wrongly costs one try.
    public static func classify(_ said: String) -> (key: String, permanent: Bool) {
        if matches(said, "Rematrix is needed|not enough information to do it|Invalid channel layout|channel layout is not supported") {
            return ("Cloud_FailChannels", true)
        }
        if matches(said, "Invalid data found|Error while decoding|could not find codec parameters|Decoder not found|Unknown decoder") {
            return ("Cloud_FailUnreadable", true)
        }
        if matches(said, "Could not find tag for codec|Could not write header|Output file does not contain") {
            return ("Cloud_FailTranscode", true)
        }
        return ("Cloud_FailUnknown", false)
    }

    private static func matches(_ said: String, _ pattern: String) -> Bool {
        said.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}
