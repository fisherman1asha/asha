import Foundation

// When to cut. A quiet part is held, longer than is comfortable; when the song opens up, every cut lands on a kick.
struct AshaVibeCut {
    enum Act { case hold, push, cut }
    private var near: Float = 0, far: Float = 0, begun = -1.0, lastCut = 0.0
    private var beat = AshaBeat()
    private(set) var open = false

    mutating func act(bass: Float, level: Float, at time: Double) -> Act {
        if begun < 0 { begun = time; lastCut = time; near = level; far = level }
        near += (level - near) * 0.012              // about the last second and a half
        far += (level - far) * 0.0008               // about the last twenty
        let was = open
        if open { if near < far * 0.97 { open = false } } else if near > far * 1.1, near > 0.03 { open = true }
        guard beat.heard(bass, at: time) else { return .hold }
        // The moment it opens is the cut everyone waits for. Never more than two cuts a second: faster is a strobe.
        let rest = open ? (was ? 0.85 : 0.5) : 5.5
        guard time - lastCut >= rest else { return .push }
        lastCut = time
        return .cut
    }
}
