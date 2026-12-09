#if os(Linux)
// Swift 6.0.3 Linux Observation omits this fatal-handler symbol. Keep the
// failure fatal, as the runtime expects; this does not run on Apple platforms.
// Upstream: https://github.com/swiftlang/swift/pull/77890
@_cdecl("_ZN5swift9threading5fatalEPKcz")
func observationThreadingFatal() {
    fatalError("The Swift Observation runtime encountered a threading failure.")
}
#endif
