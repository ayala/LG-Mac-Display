import SwiftUI

/// Only shown for the lifetime of a pending operation.
struct ActivityRing: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            ZStack {
                Circle()
                    .stroke(AngularGradient(colors: [color.opacity(0), color], center: .center),
                            lineWidth: 1.5)
                // Round the opaque end at the gradient seam.
                Circle().fill(color).frame(width: 1.5, height: 1.5).offset(x: 5.5)
            }
            .rotationEffect(.degrees(reduceMotion ? -45 : turn * 360))
        }
        .frame(width: 11, height: 11)
    }
}
