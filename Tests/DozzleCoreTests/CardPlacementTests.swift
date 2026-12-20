import CoreGraphics
import Foundation
import Testing
@testable import DozzleCore

// A 1512×982 laptop screen with a 37 pt menu bar and a 70 pt Dock along the bottom.
private let laptop = CGRect(x: 0, y: 70, width: 1512, height: 875)
// An external display to the right of it, taller, with no Dock.
private let external = CGRect(x: 1512, y: -200, width: 2560, height: 1415)

@Suite struct CardPlacementTests {
    @Test func defaultsToTheUpperLeftBelowTheMenuBar() {
        let topLeft = CardPlacement.defaultTopLeft(in: laptop)
        #expect(topLeft == CGPoint(x: 24, y: 945 - 24))

        let frame = CardPlacement.defaultFrame(size: CGSize(width: 440, height: 300), in: laptop)
        #expect(frame.minX == laptop.minX + 24)
        #expect(frame.maxY == laptop.maxY - 24)
        #expect(frame.size == CGSize(width: 440, height: 300))
        #expect(laptop.contains(frame))
    }

    @Test func followsTheScreensOriginOnASecondDisplay() {
        let topLeft = CardPlacement.defaultTopLeft(in: external)
        #expect(topLeft == CGPoint(x: 1512 + 24, y: 1215 - 24))
    }

    /// PulseDesk sits at the upper-right with the same margins: on any screen wide enough for both
    /// 440 pt cards, they don't overlap.
    @Test func leavesRoomForPulseDeskInTheUpperRight() {
        let size = CGSize(width: 440, height: 300)
        let dozzle = CardPlacement.defaultFrame(size: size, in: laptop)
        let pulse = CGRect(x: laptop.maxX - size.width - CardPlacement.margin,
                           y: laptop.maxY - CardPlacement.margin - size.height,
                           width: size.width, height: size.height)
        #expect(!dozzle.intersects(pulse))
        #expect(dozzle.maxY == pulse.maxY) // same top edge, side by side
    }

    @Test func keepsASavedPositionThatIsStillOnScreen() {
        let screens = [laptop, external]
        let middle = CGRect(x: 600, y: 400, width: 440, height: 300)
        #expect(CardPlacement.isReachable(middle, on: screens))
        let onExternal = CGRect(x: 3000, y: 200, width: 440, height: 300)
        #expect(CardPlacement.isReachable(onExternal, on: screens))
        // Partly off the left edge, but most of it is still there to grab.
        let hangingOff = CGRect(x: -300, y: 400, width: 440, height: 300)
        #expect(CardPlacement.isReachable(hangingOff, on: screens))
    }

    @Test func resetsAPositionLeftOnAnUnpluggedDisplay() {
        let onExternal = CGRect(x: 3000, y: 200, width: 440, height: 300)
        #expect(!CardPlacement.isReachable(onExternal, on: [laptop]))
        #expect(!CardPlacement.isReachable(onExternal, on: []))
    }

    @Test func aSliverAlongAnEdgeDoesNotCount() {
        // 10 pt of the card pokes in from the right of the laptop screen once the external is gone.
        let sliver = CGRect(x: laptop.maxX - 10, y: 400, width: 440, height: 300)
        #expect(!CardPlacement.isReachable(sliver, on: [laptop]))
        // Hidden under the menu bar: only 5 pt overlaps the visible frame.
        let underMenuBar = CGRect(x: 200, y: laptop.maxY - 5, width: 440, height: 300)
        #expect(!CardPlacement.isReachable(underMenuBar, on: [laptop]))
        // Exactly the minimum is enough.
        let justEnough = CGRect(x: laptop.maxX - CardPlacement.minimumVisible, y: 400, width: 440, height: 300)
        #expect(CardPlacement.isReachable(justEnough, on: [laptop]))
    }

    @Test func aSmallCardOnlyNeedsToBeFullyVisible() {
        let tiny = CGRect(x: 100, y: 200, width: 30, height: 20)
        #expect(CardPlacement.isReachable(tiny, on: [laptop]))
    }
}
