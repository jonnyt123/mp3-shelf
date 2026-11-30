import Foundation

// Native target regression. No provider requests are performed.
@main
enum NativeAudioEngineResolverPolicyTests {
    static func main() throws {
        precondition(!NativeAudioEngine.legacyResolverAvailable)
        do {
            try NativeAudioEngine.requireLegacyResolver()
            fatalError("Incompatible legacy resolver must not run")
        } catch let failure as NativeAudioEngine.Failure {
            guard case .legacyResolverUnavailable = failure else {
                fatalError("Unexpected resolver failure")
            }
            precondition(!failure.shouldRetrySourceLookup)
            precondition(failure.localizedDescription.contains("authorized catalog"))
        }
        print("PASS: legacy resolver is blocked before network work and is non-retryable")
    }
}
