import AppKit
import Testing
@testable import LGMacDisplay

@Suite("Status panel placement") @MainActor
struct StatusPanelTests {
    private let bounds = NSRect(x: -1600, y: 130, width: 1600, height: 900)

    @Test func staysUnderStatusItemWhenContentChanges() {
        let button = NSRect(x: -930, y: bounds.maxY, width: 30, height: 24)
        let cases: [(CGFloat, CGFloat)] = [(270.5, 271), (419, 419), (1500, 890)]
        for (height, expected) in cases {
            let frame = StatusPanel.placement(size: .init(width: 340, height: height), anchor: button, bounds: bounds)
            #expect(frame.midX == button.midX)
            #expect(frame.maxY == button.minY - 4)
            #expect(frame.height == expected)
            #expect(bounds.contains(frame))
        }
    }

    @Test(arguments: [-1600.0, -24.0])
    func staysInsideCurrentDisplay(x: Double) {
        let button = NSRect(x: x, y: bounds.maxY + 8, width: 24, height: 24)
        let frame = StatusPanel.placement(size: .init(width: 340, height: 400), anchor: button, bounds: bounds)
        #expect(bounds.insetBy(dx: 6, dy: 0).contains(frame))
        #expect(frame.maxY == bounds.maxY - 4)
    }
}
