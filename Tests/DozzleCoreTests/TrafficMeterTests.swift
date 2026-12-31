import Foundation
import Testing
@testable import DozzleCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

@Suite struct TrafficMeterTests {
    @Test func ratesComeFromCounterDifferences() {
        var m = TrafficMeter(capacity: 10)
        for s in 0...5 { m.record("a", rx: 1000 + Double(s) * 200, tx: Double(s) * 50, now: at(Double(s))) }
        m.sample(now: at(5))
        #expect(m.rates["a"] == TrafficRate(down: 200, up: 50))
        #expect(m.down.values == [200])
        #expect(m.up.values == [50])
        // The next window starts from the last reading, so nothing is counted twice or lost.
        m.record("a", rx: 4000, tx: 250, now: at(10))
        m.sample(now: at(10))
        #expect(m.rates["a"] == TrafficRate(down: 400, up: 0))
    }

    @Test func theFirstReadingIsOnlyABaseline() {
        var m = TrafficMeter(capacity: 10)
        m.record("a", rx: 9e12, tx: 9e12, now: t0)
        m.sample(now: at(5))
        #expect(m.rates.isEmpty)
        #expect(m.down.values.isEmpty)
        #expect(m.hasData)
    }

    @Test func unevenArrivalDoesNotSkewTheRate() {
        var m = TrafficMeter(capacity: 10)
        m.record("a", rx: 0, tx: 0, now: t0)
        m.record("a", rx: 400, tx: 0, now: at(4)) // 100 B/s, last heard a second before sampling
        m.sample(now: at(5))
        #expect(m.rates["a"]?.down == 100)
    }

    @Test func resetCountersAndGapsDoNotSpike() {
        var m = TrafficMeter(capacity: 10)
        m.record("a", rx: 1_000_000, tx: 1_000_000, now: t0)
        m.record("a", rx: 10, tx: 10, now: at(2)) // restarted
        m.sample(now: at(5))
        #expect(m.rates["a"] == TrafficRate())

        // Back after a minute's outage: the bytes in between aren't one sample's traffic.
        m.record("a", rx: 60_000_000, tx: 10, now: at(62))
        m.record("a", rx: 60_000_300, tx: 10, now: at(65))
        m.sample(now: at(65))
        #expect(m.rates["a"]?.down == 100)
    }

    @Test func silentAndForgottenContainersDropOut() {
        var m = TrafficMeter(capacity: 10)
        for id in ["a", "b", "c"] {
            m.record(id, rx: 0, tx: 0, now: t0)
            m.record(id, rx: 500, tx: 0, now: at(5))
        }
        m.sample(now: at(5))
        #expect(m.total.down == 300)
        m.forget("a")
        m.keepOnly { $0 != "b" }
        #expect(m.total.down == 100)
        m.sample(now: at(30)) // nothing heard from "c" for 25 s
        #expect(m.rates.isEmpty)
        #expect(m.down.values == [300]) // no new readings, no made-up points
    }

    @Test func backfillsFromDeltaEncodedHistory() {
        var m = TrafficMeter(capacity: 3)
        #expect(m.needsBackfill(now: t0))
        // First value absolute; then 1/s readings. "b" is newer, so its history lines up at the end.
        m.backfill(["a": (rx: [5000, 10, 10, 20, 20, 30, 50], tx: [0, 1, 1, 1, 1, 1, 1]),
                    "b": (rx: [9000, 100, 100], tx: [0, -500, 0])], secondsPerSample: 2, now: t0)
        #expect(m.down.values == [10, 20, 140])
        #expect(m.up.values == [1, 1, 1]) // a negative difference is a reset, not traffic
        #expect(m.rates["b"] == TrafficRate(down: 100, up: 0))
        #expect(!m.needsBackfill(now: at(6)))
        #expect(m.needsBackfill(now: at(60)))
    }

    @Test func tooLittleHistoryLeavesTheMeterAlone() {
        var m = TrafficMeter(capacity: 3)
        m.backfill(["a": (rx: [5000, 10], tx: [0, 1])], secondsPerSample: 5, now: t0)
        #expect(m.down.values.isEmpty)
        #expect(m.needsBackfill(now: t0))
    }

    @Test func labels() {
        #expect(TrafficRate.label(0) == "0 B/s")
        #expect(TrafficRate.label(-5) == "0 B/s")
        #expect(TrafficRate.label(412_300) == "412 KB/s")
        #expect(TrafficRate.label(2_940_000) == "2.9 MB/s")
        #expect(TrafficRate.label(9_970_000) == "10 MB/s")
        #expect(TrafficRate.label(999_700) == "1.0 MB/s")
    }
}

@Suite struct HomelabTrafficTests {
    private func ev(_ name: String, _ json: String) -> SSEEvent { SSEEvent(event: name, data: json) }

    private func column(_ perSecond: Int) -> String { "[1000" + String(repeating: ",\(perSecond)", count: 10) + "]" }

    private func list() -> String {
        """
        [{"id":"aaaaaaaaaaaa","name":"web","state":"running","host":"H1",
          "stats":{"networkRxTotal":\(column(100)),"networkTxTotal":\(column(5))}},
         {"id":"bbbbbbbbbbbb","name":"db","state":"running","host":"H1",
          "stats":{"networkRxTotal":\(column(0)),"networkTxTotal":\(column(300))}},
         {"id":"cccccccccccc","name":"old","state":"exited","host":"H1",
          "stats":{"networkRxTotal":\(column(9999)),"networkTxTotal":\(column(9999))}}]
        """
    }

    @Test func snapshotIsFullAtConnectAndRanksContainers() {
        var s = HomelabState()
        s.apply(ev("containers-changed", list()), now: t0)
        let n = s.snapshot(now: t0).network
        #expect(n?.total == TrafficRate(down: 100, up: 305)) // the exited container doesn't count
        #expect(n?.downHistory == [100, 100])
        #expect(n?.busiest.map(\.name) == ["db", "web"])
    }

    @Test func liveStatsContinueFromTheBackfill() {
        var s = HomelabState()
        s.apply(ev("containers-changed", list()), now: t0)
        s.sampleHistory(now: t0)
        for i in 0...5 {
            s.apply(ev("container-stat", #"{"id":"aaaaaaaaaaaa","cpu":1,"networkRxTotal":\#(50_000 + i * 700),"networkTxTotal":0}"#),
                    now: at(Double(i)))
        }
        s.sampleHistory(now: at(5))
        #expect(s.snapshot(now: at(5)).network?.busiest.first?.rate.down == 700)
        #expect(s.traffic.down.values.count == 3)

        s.apply(ev("container-event", #"{"name":"die","actorId":"aaaaaaaaaaaa","host":"H1"}"#), now: at(6))
        #expect(s.snapshot(now: at(6)).network?.busiest.map(\.name) == ["db"])
    }

    @Test func noNetworkNumbersMeansNoPanelData() {
        var s = HomelabState()
        s.apply(ev("containers-changed", #"[{"id":"aaaaaaaaaaaa","name":"web","state":"running","host":"H1","stats":{"cpu":[1]}}]"#), now: t0)
        s.apply(ev("container-stat", #"{"id":"aaaaaaaaaaaa","cpu":12.5}"#), now: t0)
        #expect(s.snapshot(now: t0).network == nil)
    }
}
