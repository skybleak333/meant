import SwiftUI

/// The voice as a row of bars: the newest sound is on the right, silence is a line of dots.
struct VoiceWave: View {
    let levels: [Float]

    var body: some View {
        Canvas { context, size in
            let pitch: CGFloat = 5, width: CGFloat = 2.5
            let count = max(1, Int(size.width / pitch))
            for index in 0..<count {
                let source = levels.count - count + index
                let level = source >= 0 && source < levels.count ? CGFloat(min(1, max(0, levels[source]))) : 0
                let height = max(width, level * size.height)
                let bar = CGRect(x: CGFloat(index) * pitch, y: (size.height - height) / 2, width: width, height: height)
                // Older sound fades out to the left.
                let age = CGFloat(index) / CGFloat(count)
                context.fill(Path(roundedRect: bar, cornerRadius: width / 2), with: .color(.accentColor.opacity(0.25 + 0.75 * age)))
            }
        }
        .accessibilityHidden(true)
    }
}
