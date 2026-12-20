import CoreGraphics
import Foundation

/// Where the desktop card goes. Pure frame math in AppKit's bottom-left-origin screen coordinates,
/// so the app can test it without a window server.
///
/// The card defaults to the **upper-left** of the main screen's visible frame (below the menu bar,
/// clear of the Dock). PulseDesk, its sibling, defaults to the upper-right with the same 24 pt
/// margins, so the two cards sit side by side without overlapping.
public enum CardPlacement {
    /// Gap between the card and the visible frame's top and left edges. Matches PulseDesk.
    public static let margin: CGFloat = 24

    /// How much of the card must still be on a screen for a saved position to be kept. Less than
    /// this (a display was unplugged or its resolution dropped) and the card goes back to the default.
    public static let minimumVisible: CGFloat = 40

    /// The default top-left corner of the card within a screen's visible frame.
    public static func defaultTopLeft(in visibleFrame: CGRect) -> CGPoint {
        CGPoint(x: visibleFrame.minX + margin, y: visibleFrame.maxY - margin)
    }

    /// The default frame for a card of `size` within a screen's visible frame.
    public static func defaultFrame(size: CGSize, in visibleFrame: CGRect) -> CGRect {
        let topLeft = defaultTopLeft(in: visibleFrame)
        return CGRect(x: topLeft.x, y: topLeft.y - size.height, width: size.width, height: size.height)
    }

    /// Whether enough of `frame` is on one of the screens to see it and drag it back.
    /// A sliver along an edge doesn't count: the card would be on screen in name only.
    public static func isReachable(_ frame: CGRect, on visibleFrames: [CGRect]) -> Bool {
        let needW = min(minimumVisible, frame.width)
        let needH = min(minimumVisible, frame.height)
        return visibleFrames.contains { screen in
            let overlap = screen.intersection(frame)
            return !overlap.isNull && overlap.width >= needW && overlap.height >= needH
        }
    }
}
