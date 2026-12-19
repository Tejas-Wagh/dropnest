import Foundation

/// Recognises a quick side-to-side shake of the pointer.
public struct ShakeDetector: Sendable {
    private let travel: Double
    private let reversalsNeeded: Int
    private let window: TimeInterval

    private var extreme: Double?
    private var direction = 0.0
    private var reversals: [TimeInterval] = []

    /// - Parameters:
    ///   - travel: how far (in points) the pointer must go before a change of direction counts.
    ///   - reversalsNeeded: changes of direction that make a shake.
    ///   - window: seconds in which they must all happen.
    public init(travel: Double = 30, reversalsNeeded: Int = 3, window: TimeInterval = 0.8) {
        self.travel = travel
        self.reversalsNeeded = reversalsNeeded
        self.window = window
    }

    /// Feed pointer positions as they arrive; returns true at the moment a shake completes.
    public mutating func add(x: Double, at time: TimeInterval) -> Bool {
        guard let turn = extreme else {
            extreme = x
            return false
        }
        let delta = x - turn
        if direction == 0 {
            if abs(delta) >= travel { direction = delta < 0 ? -1 : 1; extreme = x }
            return false
        }
        if delta * direction > 0 {
            extreme = x
            return false
        }
        guard abs(delta) >= travel else { return false }
        direction = -direction
        extreme = x
        reversals = reversals.filter { time - $0 <= window } + [time]
        guard reversals.count >= reversalsNeeded else { return false }
        self = ShakeDetector(travel: travel, reversalsNeeded: reversalsNeeded, window: window)
        return true
    }
}
