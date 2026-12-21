import Foundation

/// Monotonic session clock in seconds; starts at 0 when created.
public final class SessionClock: @unchecked Sendable {
    private let start: UInt64

    public init() {
        start = DispatchTime.now().uptimeNanoseconds
    }

    public func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds &- start) / 1e9
    }

    public func ms(since t: Double) -> Double {
        (now() - t) * 1000
    }
}
