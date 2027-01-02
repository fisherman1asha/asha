import AppKit
import Vision

// What can be known of a song besides its words, for the pigeon who chooses the pictures:
// what its cover shows, and what the page and the people on it say.
enum AshaSongSigns {
    // Seen on this Mac by the system itself; only these words go further, never the picture.
    static func cover(_ image: CGImage) -> String {
        var said: [String] = []
        let sorts = VNClassifyImageRequest(), faces = VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([sorts, faces])
        let seen = (sorts.results ?? []).filter { $0.confidence > 0.35 }.prefix(9).map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        if !seen.isEmpty { said.append("shows " + seen.joined(separator: ", ")) }
        if let count = faces.results?.count, count > 0 { said.append(count == 1 ? "one face" : "\(count) faces") }
        if let colour = colour(image) { said.append(colour) }
        return said.joined(separator: "; ")
    }

    private static func colour(_ image: CGImage) -> String? {
        let side = 12
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        return AshaVibe.colour((0..<side * side).map { (Double(bytes[$0 * 4]) / 255, Double(bytes[$0 * 4 + 1]) / 255, Double(bytes[$0 * 4 + 2]) / 255) })
    }

    // Tags, the description and the comments already on the page. Short comments ("peak", a heart) say nothing about a picture.
    static let script = #"""
    (() => {
      const text = (s, n) => (document.querySelector(s)?.innerText || '').replace(/\s+/g, ' ').trim().slice(0, n);
      const yt = /(^|\.)youtube\.com$/.test(location.hostname), sc = /(^|\.)soundcloud\.com$/.test(location.hostname);
      const all = s => [...document.querySelectorAll(s)].slice(0, 60).map(e => (e.innerText || '').replace(/\s+/g, ' ').trim());
      let tags = '', about = '', comments = [];
      if (yt) {
        tags = document.querySelector('meta[name=keywords]')?.content || '';
        about = text('ytd-watch-metadata #description', 300);
        comments = all('ytd-comment-thread-renderer #content-text');
      } else if (sc) {
        tags = text('.soundTags', 200);
        about = text('.truncatedAudioInfo__content', 300);
        comments = all('.commentItem__body');
      }
      comments = comments.filter(c => c.length >= 28 && !/https?:|www\.|\d:\d\d/.test(c)).sort((a, b) => b.length - a.length).slice(0, 8).map(c => c.slice(0, 180));
      return [tags && 'Tags: ' + tags.slice(0, 200), about && 'About: ' + about, comments.length && 'Listeners:\n- ' + comments.join('\n- ')].filter(Boolean).join('\n');
    })()
    """#
}
