import Foundation

/// Where a picture of the given size lies inside a view that shows it whole, with bars on two sides.
public enum PictureFit {
    public static func rect(picture: CGSize, in view: CGSize) -> CGRect {
        guard picture.width > 0, picture.height > 0, view.width > 0, view.height > 0 else { return .zero }
        let scale: CGFloat = min(view.width / picture.width, view.height / picture.height)
        let width: CGFloat = picture.width * scale
        let height: CGFloat = picture.height * scale
        return CGRect(x: (view.width - width) / 2, y: (view.height - height) / 2, width: width, height: height)
    }
}

/// The time both videos of a comparison really show, on the clock of video A. B shows `t + offset`.
public struct CompareWindow: Equatable, Sendable {
    public let lower, upper: Double

    /// nil if the two videos have no moment in common. `other` is nil without a second video.
    public init?(first: Double, other: Double?, offset: Double) {
        let lower: Double = other == nil ? 0 : max(0, -offset)
        let upper: Double = min(first, other.map { $0 - offset } ?? first)
        guard lower.isFinite, upper.isFinite, upper > lower else { return nil }
        self.lower = lower
        self.upper = upper
    }

    public func contains(_ t: Double) -> Bool { t >= lower && t <= upper }
    public func clamp(_ t: Double) -> Double { min(upper, max(lower, t)) }
}
