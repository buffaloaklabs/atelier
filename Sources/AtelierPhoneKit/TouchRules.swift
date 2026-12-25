/// What the touch surface makes of UIKit's recognizers, where a test can reach it.
public enum TouchRules {
    /// Whether a pinch with `touches` fingers on the screen is one (decision 1632). Once one finger of two is lifted the
    /// pinch's center jumps to the other, which is not a movement. A pinch on a trackpad has no touches at all.
    public static func countsAsPinch(touches: Int) -> Bool { touches != 1 }
}
