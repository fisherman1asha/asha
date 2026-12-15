import AppKit

// Run: swiftc -parse-as-library PageFilterTests.swift AshaPageFilter.swift AshaLocalization.swift -o /tmp/page-filter && /tmp/page-filter
@main struct PageFilterTests {
    static func main() {
        func close(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat), _ tolerance: CGFloat = 0.03) -> Bool {
            abs(a.0 - b.0) <= tolerance && abs(a.1 - b.1) <= tolerance && abs(a.2 - b.2) <= tolerance
        }
        precondition(AshaPageFilter.none.filters.isEmpty)
        for filter in AshaPageFilter.allCases where filter != .none {
            precondition(!filter.filters.isEmpty, "\(filter) has a filter")
        }
        let red = AshaPageFilter.grayscale.apply(red: 1, green: 0, blue: 0)
        precondition(abs(red.0 - red.1) < 0.01 && abs(red.1 - red.2) < 0.01 && red.0 > 0.05, "black and white has no colour: \(red)")
        precondition(close(AshaPageFilter.grayscale.apply(red: 1, green: 1, blue: 1), (1, 1, 1)), "white stays white")
        precondition(close(AshaPageFilter.invert.apply(red: 1, green: 1, blue: 1), (0, 0, 0)), "white becomes black")
        precondition(close(AshaPageFilter.invert.apply(red: 0, green: 0, blue: 0), (1, 1, 1)), "black becomes white")
        let blue = AshaPageFilter.invert.apply(red: 0, green: 0, blue: 0.8)
        precondition(blue.2 > blue.0 && blue.2 > blue.1, "inverted blue is still blue: \(blue)")
        for filter in [AshaPageFilter.protanopia, .deuteranopia, .tritanopia] {
            precondition(close(filter.apply(red: 1, green: 1, blue: 1), (1, 1, 1), 0.05), "\(filter) keeps white")
            precondition(close(filter.apply(red: 0, green: 0, blue: 0), (0, 0, 0)), "\(filter) keeps black")
        }
        // Red and green, told apart by most people, come close without red cones.
        let r = AshaPageFilter.protanopia.apply(red: 0.8, green: 0.2, blue: 0.1), g = AshaPageFilter.protanopia.apply(red: 0.45, green: 0.45, blue: 0.1)
        precondition(abs(r.0 - g.0) + abs(r.1 - g.1) < 0.6, "protanopia brings red and green together: \(r) \(g)")
        let warm = AshaPageFilter.warm.apply(red: 1, green: 1, blue: 1)
        precondition(warm.0 > warm.2 + 0.1, "warm light has less blue")
        print("page filters: ok")
    }
}
