import SwiftUI

struct FramingGuideLine: Equatable {
    let start: CGPoint
    let end: CGPoint
}

/// Geometry for the optional framing guide. Pure functions so the layout can be unit tested.
enum FramingGuide {
    static let defaultAspectRatio: CGFloat = 16.0 / 9.0

    /// The area the picture occupies when scaled to fit `size` without cropping, centred.
    static func videoRect(aspectRatio: CGFloat, in size: CGSize) -> CGRect {
        guard aspectRatio > 0, size.width > 0, size.height > 0 else { return .zero }
        let fitted: CGSize
        if size.width / size.height > aspectRatio {
            fitted = CGSize(width: size.height * aspectRatio, height: size.height)
        } else {
            fitted = CGSize(width: size.width, height: size.width / aspectRatio)
        }
        return CGRect(
            x: (size.width - fitted.width) / 2,
            y: (size.height - fitted.height) / 2,
            width: fitted.width,
            height: fitted.height
        )
    }

    /// Rule-of-thirds lines (two vertical, two horizontal) plus a short cross at the centre.
    static func lines(in rect: CGRect) -> [FramingGuideLine] {
        guard rect.width > 0, rect.height > 0 else { return [] }
        let thirdX = rect.width / 3
        let thirdY = rect.height / 3
        let tick = min(rect.width, rect.height) * 0.04
        return [
            FramingGuideLine(start: CGPoint(x: rect.minX + thirdX, y: rect.minY), end: CGPoint(x: rect.minX + thirdX, y: rect.maxY)),
            FramingGuideLine(start: CGPoint(x: rect.minX + 2 * thirdX, y: rect.minY), end: CGPoint(x: rect.minX + 2 * thirdX, y: rect.maxY)),
            FramingGuideLine(start: CGPoint(x: rect.minX, y: rect.minY + thirdY), end: CGPoint(x: rect.maxX, y: rect.minY + thirdY)),
            FramingGuideLine(start: CGPoint(x: rect.minX, y: rect.minY + 2 * thirdY), end: CGPoint(x: rect.maxX, y: rect.minY + 2 * thirdY)),
            FramingGuideLine(start: CGPoint(x: rect.midX - tick, y: rect.midY), end: CGPoint(x: rect.midX + tick, y: rect.midY)),
            FramingGuideLine(start: CGPoint(x: rect.midX, y: rect.midY - tick), end: CGPoint(x: rect.midX, y: rect.midY + tick)),
        ]
    }
}

struct FramingGuideOverlay: View {
    let aspectRatio: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let rect = FramingGuide.videoRect(aspectRatio: aspectRatio, in: proxy.size)
            Path { path in
                for line in FramingGuide.lines(in: rect) {
                    path.move(to: line.start)
                    path.addLine(to: line.end)
                }
            }
            .stroke(.white.opacity(0.55), lineWidth: 1)
            .shadow(color: .black.opacity(0.5), radius: 0.5)
        }
        .allowsHitTesting(false)
        .accessibilityLabel("Framing guide: rule of thirds lines and centre marks")
    }
}
