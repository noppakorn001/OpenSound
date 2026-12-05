import Foundation

@main struct BatteryAlertTests {
    static func main() {
        var tracker = BatteryAlertTracker()
        // Above every threshold, unknown and zero readings never alert.
        assert(tracker.update(part: "Earbuds", level: 80, charging: false) == nil)
        assert(tracker.update(part: "Earbuds", level: nil, charging: false) == nil)
        assert(tracker.update(part: "Case", level: 0, charging: false) == nil)
        // Falling through 20% alerts once.
        assert(tracker.update(part: "Earbuds", level: 20, charging: false) == .init(part: "Earbuds", level: 20, threshold: 20))
        assert(tracker.update(part: "Earbuds", level: 19, charging: false) == nil)
        // A small wobble back up does not re-arm.
        assert(tracker.update(part: "Earbuds", level: 24, charging: false) == nil)
        assert(tracker.update(part: "Earbuds", level: 18, charging: false) == nil)
        // Falling through 10% alerts again, once.
        assert(tracker.update(part: "Earbuds", level: 10, charging: false)?.threshold == 10)
        assert(tracker.update(part: "Earbuds", level: 8, charging: false) == nil)
        // Rising past 10% + margin re-arms only the 10% alert.
        assert(tracker.update(part: "Earbuds", level: 16, charging: false) == nil)
        assert(tracker.update(part: "Earbuds", level: 10, charging: false)?.threshold == 10)
        // Parts are independent.
        assert(tracker.update(part: "Case", level: 15, charging: false)?.threshold == 20)
        // Charging re-arms everything for that part.
        assert(tracker.update(part: "Earbuds", level: 9, charging: true) == nil)
        assert(tracker.update(part: "Earbuds", level: 9, charging: false)?.threshold == 10)
        // Starting below both thresholds alerts at the lower one only.
        var fresh = BatteryAlertTracker()
        assert(fresh.update(part: "Headphones", level: 5, charging: false)?.threshold == 10)
        assert(fresh.update(part: "Headphones", level: 5, charging: false) == nil)
        fresh.reset()
        assert(fresh.update(part: "Headphones", level: 5, charging: false)?.threshold == 10)

        let now = Date(timeIntervalSince1970: 1000)
        assert(WakeSchedule.next(connected: true, lastPoll: now, interfaceVisible: true, reconnectAt: nil) == now.addingTimeInterval(5))
        assert(WakeSchedule.next(connected: true, lastPoll: now, interfaceVisible: false, reconnectAt: nil) == now.addingTimeInterval(60))
        assert(WakeSchedule.next(connected: false, lastPoll: now, interfaceVisible: true, reconnectAt: nil) == nil)
        assert(WakeSchedule.next(connected: false, lastPoll: now, interfaceVisible: false, reconnectAt: now) == now)
        print("Battery alert and wake schedule tests passed")
    }
}
