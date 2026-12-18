import SwiftUI

/// One complete frame. The paused dots are never a layer under the live signal.
struct Waveform: View {
    let live: Bool
    let samples: [Double]
    let time: TimeInterval

    var body: some View {
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            let capsule = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
            let background = Color(red: 0.064, green: 0.082, blue: 0.106).opacity(0.78)
            context.fill(capsule, with: .color(background))
            let center = Double(samples.count - 1) / 2
            var marks = Path()
            for i in samples.indices {
                let offset = Double(i) - center
                let x = size.width / 2 + offset * 4
                let y = size.height / 2
                if live {
                    let taper = 0.38 + 0.62 * cos(offset * 0.119)
                    let ripple = (1 + sin(time * 5.2 - Double(i) * 0.48)) / 2
                    let height = 4 + (3.5 * ripple + 10.5 * min(1, max(0, samples[i]))) * taper
                    marks.addRoundedRect(in: CGRect(x: x - 1, y: y - height / 2, width: 2, height: height),
                                         cornerSize: CGSize(width: 1, height: 1))
                } else {
                    marks.addEllipse(in: CGRect(x: x - 0.85, y: y - 0.85, width: 1.7, height: 1.7))
                }
            }
            let ink = live ? Color(red: 0.39, green: 0.94, blue: 0.77) : Color(white: 0.09)
            context.fill(marks, with: .color(ink))
            if !live { context.stroke(marks, with: .color(Color(white: 0.50)), lineWidth: 0.25) }
        }
        .frame(width: 126, height: 24)
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}
