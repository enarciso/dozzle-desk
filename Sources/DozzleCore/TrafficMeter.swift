import Foundation

/// Bytes per second in and out.
public struct TrafficRate: Sendable, Equatable {
    public var down: Double
    public var up: Double
    public var total: Double { down + up }

    public init(down: Double = 0, up: Double = 0) {
        self.down = down
        self.up = up
    }

    /// "0 B/s", "412 KB/s", "2.9 MB/s". Decimal units, like Finder and Activity Monitor.
    public static func label(_ bytesPerSecond: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var v = max(0, bytesPerSecond), i = 0
        while v >= 999.5, i < units.count - 1 { v /= 1000; i += 1 }
        // One decimal only where it says something: "2.9 MB/s", but "412 KB/s" and "38 MB/s".
        return i >= 1 && v < 9.95 ? String(format: "%.1f %@/s", v, units[i]) : String(format: "%.0f %@/s", v, units[i])
    }
}

/// Turns the cumulative per-container byte counters Dozzle streams (about one a second) into
/// rates and a history of the total. Pure: callers pass `now`.
///
/// The counters are Docker's, per container network interface. So traffic between two containers
/// counts on both sides, and containers on the host's network report nothing.
public struct TrafficMeter: Sendable {
    private struct Counter {
        var rx: Double, tx: Double
        var at: Date
        /// Bytes counted since `windowStart`, the reading the last sample ended on.
        var windowStart: Date
        var windowRx = 0.0, windowTx = 0.0
    }

    /// Readings further apart than this (a lost connection, sleep) aren't compared: their bytes
    /// would all land on one sample as a false spike.
    static let maxGap: TimeInterval = 15

    private var counters: [String: Counter] = [:]
    public private(set) var rates: [String: TrafficRate] = [:]
    public private(set) var down: RingBuffer
    public private(set) var up: RingBuffer
    /// False until any counter is above zero. Older Dozzle versions, and Kubernetes without kubelet
    /// access, never report network numbers.
    public private(set) var hasData = false
    private var lastSample: Date?

    public init(capacity: Int) {
        down = RingBuffer(capacity: capacity)
        up = RingBuffer(capacity: capacity)
    }

    public var total: TrafficRate {
        rates.values.reduce(into: TrafficRate()) { $0.down += $1.down; $0.up += $1.up }
    }

    // MARK: Live readings

    public mutating func record(_ id: String, rx: Double, tx: Double, now: Date) {
        if rx > 0 || tx > 0 { hasData = true }
        guard var c = counters[id], now >= c.at, now.timeIntervalSince(c.at) <= Self.maxGap else {
            counters[id] = Counter(rx: rx, tx: tx, at: now, windowStart: now)
            return
        }
        // A counter that went backwards started over (the container restarted).
        c.windowRx += max(0, rx - c.rx)
        c.windowTx += max(0, tx - c.tx)
        c.rx = rx
        c.tx = tx
        c.at = now
        counters[id] = c
    }

    /// The container stopped or went away; a later start begins from its new counters.
    public mutating func forget(_ id: String) {
        counters[id] = nil
        rates[id] = nil
    }

    public mutating func keepOnly(_ isKept: (String) -> Bool) {
        counters = counters.filter { isKept($0.key) }
        rates = rates.filter { isKept($0.key) }
    }

    /// Closes the current window: updates every rate and appends the total to the history.
    /// Each rate spans the container's own readings, so uneven arrival doesn't make it ripple.
    public mutating func sample(now: Date) {
        var advanced = false
        for (id, c) in counters {
            let span = c.at.timeIntervalSince(c.windowStart)
            if span > 0.5 {
                rates[id] = TrafficRate(down: c.windowRx / span, up: c.windowTx / span)
                counters[id] = Counter(rx: c.rx, tx: c.tx, at: c.at, windowStart: c.at)
                advanced = true
            } else if now.timeIntervalSince(c.at) > Self.maxGap {
                forget(id)
            }
        }
        guard advanced else { return }
        lastSample = now
        down.append(total.down)
        up.append(total.up)
    }

    // MARK: Backfill

    /// True at launch, and after a gap that left a hole in the history.
    public func needsBackfill(now: Date) -> Bool {
        lastSample.map { now.timeIntervalSince($0) > Self.maxGap } ?? true
    }

    /// Rebuilds the history from the last five minutes Dozzle keeps for each container: one
    /// reading a second, delta-encoded (the first value absolute, the rest differences).
    /// `secondsPerSample` readings make one point. Does nothing if there's too little to use.
    public mutating func backfill(_ columns: [String: (rx: [Double], tx: [Double])], secondsPerSample: Int, now: Date) {
        let size = max(1, secondsPerSample)
        // Newest first, so containers with shorter histories line up at the present.
        func points(_ column: [Double]) -> [Double] {
            let deltas = Array(column.dropFirst().reversed())
            return stride(from: 0, to: deltas.count - deltas.count % size, by: size).map { start in
                deltas[start..<(start + size)].reduce(0) { $0 + max(0, $1) } / Double(size)
            }
        }
        var totals: [TrafficRate] = []
        var latest: [String: TrafficRate] = [:]
        var sawTraffic = false
        for (id, column) in columns {
            let rx = points(column.rx), tx = points(column.tx)
            let n = min(rx.count, tx.count)
            guard n > 0 else { continue }
            if (column.rx.first ?? 0) > 0 || (column.tx.first ?? 0) > 0 || rx.contains(where: { $0 > 0 })
                || tx.contains(where: { $0 > 0 }) { sawTraffic = true }
            latest[id] = TrafficRate(down: rx[0], up: tx[0])
            if totals.count < n { totals += Array(repeating: TrafficRate(), count: n - totals.count) }
            for i in 0..<n {
                totals[i].down += rx[i]
                totals[i].up += tx[i]
            }
        }
        guard !totals.isEmpty else { return }
        hasData = hasData || sawTraffic
        rates = latest
        down = RingBuffer(capacity: down.capacity)
        up = RingBuffer(capacity: up.capacity)
        for t in totals.reversed() {
            down.append(t.down)
            up.append(t.up)
        }
        lastSample = now
    }
}
