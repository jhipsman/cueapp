import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@main
struct FrameTests {
    static func main() {
        let box = CGRect(x: 0, y: 0, width: 200, height: 40)
        let pairs: [(CueRegion, CueRegion, CueEvent)] = [
            (.playerTitle, .playerEpisode, .playerOverlap), (.playerTime, .playerActions, .playerOverlap),
            (.posterImage, .posterTitle, .posterOverlap), (.posterTitle, .posterEpisode, .posterOverlap),
            (.banner, .facts, .bannerOverlap), (.liveTitle, .liveTime, .liveOverlap),
            (.titleLogo, .titleText, .titleOverlap), (.askTitle, .askHint, .askOverlap),
            (.askButton, .queryBox, .searchOverlap), (.sections, .options, .settingsOverlap)
        ]
        for (a, b, issue) in pairs {
            precondition(CueRegion.detect([a: box, b: box.offsetBy(dx: 20, dy: 18)]) == [issue])
            precondition(CueRegion.detect([a: box, b: box.offsetBy(dx: 0, dy: 40)]).isEmpty)
        }
        precondition(CueRegion.detect([.banner: box, .titleLogo: box]).isEmpty)
        let viewport = CGRect(x: 0, y: 470, width: 1600, height: 480)
        let image = CGRect(x: 20, y: 452, width: 224, height: 336)
        let title = box.offsetBy(dx: 20, dy: 800)
        let frames: [CueRegion: CGRect] = [.shelfViewport: viewport, .posterImage: image, .posterTitle: title]
        precondition(CueRegion.detect(frames).isEmpty)
        for offscreen in [title.offsetBy(dx: -32, dy: 0), title.offsetBy(dx: 0, dy: 126)] {
            precondition(CueRegion.detect([.shelfViewport: viewport, .posterEpisode: offscreen]) == [.posterClipped])
        }
        precondition(CueRegion.detect([.shelfViewport: viewport, .posterImage: image.offsetBy(dx: 0, dy: -30)]) == [.posterClipped])
        precondition(CueRegion.detect([.facts: CGRect(x: 0, y: 0, width: 18, height: 36)]) == [.narrow])
        print("Header and control overlap, boundary and narrow region checks passed")
    }
}
