import AppKit
import CoreImage

// A colour filter over the page area, for reading comfort and accessibility.
// It is applied to the picture Asha shows, never to the site's own code or
// styles, and covers both engines. One choice for all windows, remembered.
enum AshaPageFilter: String, CaseIterable {
    case none, grayscale, invert, contrast, warm, protanopia, deuteranopia, tritanopia

    private static let key = "asha-page-filter"
    static let changed = Notification.Name("AshaPageFilterChanged")

    static var current: AshaPageFilter {
        get { AshaPageFilter(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .none }
        set {
            guard newValue != current else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    var title: String {
        switch self {
        case .none: return ashaText("No Filter")
        case .grayscale: return ashaText("Black and White")
        case .invert: return ashaText("Inverted Colors")
        case .contrast: return ashaText("Higher Contrast")
        case .warm: return ashaText("Warm Light")
        case .protanopia: return ashaText("As Seen with Protanopia (Red-Blind)")
        case .deuteranopia: return ashaText("As Seen with Deuteranopia (Green-Blind)")
        case .tritanopia: return ashaText("As Seen with Tritanopia (Blue-Blind)")
        }
    }

    // Rows of a colour matrix: output red, green and blue from input r, g, b.
    // The colour-blindness ones are Machado, Oliveira and Fernandes (2009) at
    // full severity: what the page looks like to someone with that vision.
    var matrix: [[CGFloat]]? {
        switch self {
        case .grayscale: return [[0.2126, 0.7152, 0.0722], [0.2126, 0.7152, 0.0722], [0.2126, 0.7152, 0.0722]]
        case .warm: return [[1, 0, 0], [0, 0.92, 0], [0, 0, 0.72]]
        case .protanopia: return [[0.152286, 1.052583, -0.204868], [0.114503, 0.786281, 0.099216], [-0.003882, -0.048116, 1.051998]]
        case .deuteranopia: return [[0.367322, 0.860646, -0.227968], [0.280085, 0.672501, 0.047413], [-0.011820, 0.042940, 0.968881]]
        case .tritanopia: return [[1.255528, -0.076749, -0.178779], [-0.078411, 0.930809, 0.147602], [0.004733, 0.691367, 0.303900]]
        case .none, .invert, .contrast: return nil
        }
    }

    var filters: [CIFilter] {
        if let matrix {
            guard let filter = CIFilter(name: "CIColorMatrix") else { return [] }
            filter.setDefaults()
            for (name, row) in zip(["inputRVector", "inputGVector", "inputBVector"], matrix) {
                filter.setValue(CIVector(x: row[0], y: row[1], z: row[2], w: 0), forKey: name)
            }
            return [filter]
        }
        switch self {
        case .invert:
            // Lightness flips; hues stay, so links stay blue and errors red.
            guard let invert = CIFilter(name: "CIColorInvert"), let hue = CIFilter(name: "CIHueAdjust") else { return [] }
            hue.setDefaults()
            hue.setValue(CGFloat.pi, forKey: kCIInputAngleKey)
            return [invert, hue]
        case .contrast:
            guard let controls = CIFilter(name: "CIColorControls") else { return [] }
            controls.setDefaults()
            controls.setValue(1.45, forKey: kCIInputContrastKey)
            controls.setValue(1.1, forKey: kCIInputSaturationKey)
            return [controls]
        default:
            return []
        }
    }

    // The filter run on one colour, for tests.
    func apply(red: CGFloat, green: CGFloat, blue: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        var image = CIImage(color: CIColor(red: red, green: green, blue: blue, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        for filter in filters {
            filter.setValue(image, forKey: kCIInputImageKey)
            image = filter.outputImage ?? image
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        CIContext(options: [.workingColorSpace: space]).render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                                                format: .RGBA8, colorSpace: space)
        return (CGFloat(pixel[0]) / 255, CGFloat(pixel[1]) / 255, CGFloat(pixel[2]) / 255)
    }
}
