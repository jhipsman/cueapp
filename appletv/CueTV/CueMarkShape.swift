import SwiftUI

// The Cue mark's outline: an even ring round a soft play button (Fire TV's
// ic_cue_mark, drawn on a 256 square).
struct CueMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 256
        let ox = rect.midX - 128 * k, oy = rect.midY - 128 * k
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * k, y: oy + y * k) }
        // An arc from one point to another round a centre; clockwise on
        // screen when `screenClockwise` (SVG's sweep flag 1).
        func arc(_ p: inout Path, from a: CGPoint, to b: CGPoint, centre c: CGPoint, radius r: CGFloat, screenClockwise: Bool) {
            let at = pt(c.x, c.y)
            let start = atan2((oy + a.y * k) - at.y, (ox + a.x * k) - at.x)
            let end = atan2((oy + b.y * k) - at.y, (ox + b.x * k) - at.x)
            // SwiftUI's y runs down, so its "clockwise: false" is clockwise on screen.
            p.addArc(center: at, radius: r * k, startAngle: .radians(start), endAngle: .radians(end), clockwise: !screenClockwise)
        }
        var p = Path()
        let outerA = CGPoint(x: 206.77, y: 198.93), outerB = CGPoint(x: 206.77, y: 57.07)
        let innerA = CGPoint(x: 175.56, y: 85.18), innerB = CGPoint(x: 175.56, y: 170.82)
        let mid = CGPoint(x: 128, y: 128)
        p.move(to: pt(outerA.x, outerA.y))
        arc(&p, from: outerA, to: outerB, centre: mid, radius: 106, screenClockwise: true)
        arc(&p, from: outerB, to: innerA, centre: CGPoint(x: 191.165, y: 71.125), radius: 21, screenClockwise: true)
        arc(&p, from: innerA, to: innerB, centre: mid, radius: 64, screenClockwise: false)
        arc(&p, from: innerB, to: outerA, centre: CGPoint(x: 191.165, y: 184.875), radius: 21, screenClockwise: true)
        p.closeSubpath()
        // The play button, its corners softened.
        p.move(to: pt(115.76, 106.20))
        p.addQuadCurve(to: pt(125.60, 100.35), control: pt(115.76, 95.00))
        p.addLine(to: pt(166.64, 122.65))
        p.addQuadCurve(to: pt(166.64, 133.35), control: pt(176.48, 128.00))
        p.addLine(to: pt(125.60, 155.65))
        p.addQuadCurve(to: pt(115.76, 149.80), control: pt(115.76, 161.00))
        p.closeSubpath()
        return p
    }
}
