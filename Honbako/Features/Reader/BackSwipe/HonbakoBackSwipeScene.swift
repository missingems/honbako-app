import SwiftUI

struct HonbakoBackSwipeScene: View {
    var cover: UIImage?
    var readsRightToLeft = true
    var moment: Double?
    @State private var start = Date.now
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || moment != nil)) { timeline in
            let moment = moment ?? (reduceMotion ? 0.42 : timeline.date.timeIntervalSince(start) / HonbakoBackSwipeMotion.length)
            let motion = HonbakoBackSwipeMotion(at: moment, readsRightToLeft: readsRightToLeft)
            Canvas { context, size in
                let unit = min(size.width / 4.3, size.height / 2.1)
                let artist = HonbakoBackSwipeArtist(motion: motion, cover: cover, dark: scheme == .dark)
                artist.drawBack(in: context, .init(turn: 0.52, middle: CGPoint(x: size.width * 0.245, y: size.height * 0.47), unit: unit))
                artist.drawFront(in: context, .init(turn: -0.52, middle: CGPoint(x: size.width * 0.755, y: size.height * 0.47), unit: unit))
            }
        }
        .accessibilityHidden(true)
    }
}

struct HonbakoBackSwipeMotion: Equatable {
    static let length = 3.6
    let finger: Double
    let lift: Double
    let leaf: Double
    let leafGoesRight: Bool

    init(at moment: Double, readsRightToLeft: Bool) {
        let time = moment - moment.rounded(.down)
        func ease(_ from: Double, _ to: Double) -> Double {
            let part = min(max((time - from) / (to - from), 0), 1)
            return part * part * (3 - 2 * part)
        }
        let leafGoes: Double = readsRightToLeft ? 1 : -1
        let agrees = HonbakoBackSwipes.place(CGPoint(x: 1, y: 0), readerIn: .landscapeRight).x > 0
        let way = agrees ? leafGoes : -leafGoes
        leafGoesRight = leafGoes > 0
        finger = way * ((ease(0.2, 0.52) - ease(0.78, 0.98)) * 1.1 - 0.55)
        lift = ease(0.76, 0.84) * (1 - ease(0.92, 1))
        let turned = ease(0.2, 0.52) * 0.62 + ease(0.5, 0.72) * 0.38
        leaf = readsRightToLeft ? turned : 1 - turned
    }
}

struct HonbakoBackSwipeCamera {
    let turn: Double
    let middle: CGPoint
    let unit: Double
    static let tilt = 0.36

    func point(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
        let across = x * cos(turn) + z * sin(turn), toward = z * cos(turn) - x * sin(turn)
        return CGPoint(x: middle.x + across * unit, y: middle.y + (y * cos(Self.tilt) + toward * sin(Self.tilt)) * unit)
    }

    func plane(_ z: Double) -> CGAffineTransform {
        let origin = point(0, 0, z), right = point(1, 0, z), down = point(0, 1, z)
        return CGAffineTransform(a: right.x - origin.x, b: right.y - origin.y, c: down.x - origin.x, d: down.y - origin.y,
                                 tx: origin.x, ty: origin.y)
    }
}

@MainActor
struct HonbakoBackSwipeArtist {
    let motion: HonbakoBackSwipeMotion
    let cover: UIImage?
    let dark: Bool

    private static let high = 1.43, thick = 0.07, corner = 0.2, rim = 0.045
    private static let body = CGRect(x: -1, y: -high / 2, width: 2, height: high)
    private var ink: Color { Color(white: 0.16) }
    private var paper: Color { Color(red: 0.985, green: 0.97, blue: 0.94) }

    func drawBack(in context: GraphicsContext, _ camera: HonbakoBackSwipeCamera) {
        drawBody(in: context, camera)
        var face = context
        face.concatenate(camera.plane(Self.thick / 2))
        let plateau = CGRect(x: -0.94, y: -Self.high / 2 + 0.06, width: 0.66, height: 0.37)
        face.fill(Path(roundedRect: plateau.offsetBy(dx: 0, dy: 0.018), cornerRadius: 0.17, style: .continuous), with: .color(.black.opacity(0.45)))
        face.fill(Path(roundedRect: plateau, cornerRadius: 0.17, style: .continuous), with: .color(Color(white: dark ? 0.27 : 0.2)))
        for x in [plateau.minX + 0.165, plateau.minX + 0.42] {
            face.fill(Self.circle(x, plateau.midY, 0.125), with: .color(Color(white: 0.34)))
            face.fill(Self.circle(x, plateau.midY, 0.108), with: .color(Color(white: 0.05)))
            face.fill(Self.circle(x, plateau.midY, 0.05), with: .color(Color(white: 0.17)))
        }
        face.fill(Self.circle(plateau.maxX - 0.07, plateau.midY + 0.06, 0.026), with: .color(Color(white: 0.86)))
        let hinge = 0.075, round = Self.corner - Self.rim + 0.03
        let screen = CGRect(x: hinge, y: -Self.high / 2 + Self.rim, width: 1 - Self.rim - hinge, height: Self.high - 2 * Self.rim)
        let glass = Path(roundedRect: screen, cornerRadii: .init(topLeading: 0.012, bottomLeading: 0.012, bottomTrailing: round, topTrailing: round), style: .continuous)
        var picture = face
        picture.clip(to: glass)
        if let cover, cover.size.width > 0, cover.size.height > 0 {
            picture.fill(glass, with: .color(Color(white: 0.1)))
            let scale = max(screen.width / cover.size.width, screen.height / cover.size.height)
            let size = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
            picture.draw(Image(uiImage: cover), in: CGRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height))
        } else {
            picture.fill(glass, with: .color(HonbakoPalette.accent))
            for (y, width) in [(-0.4, 0.5), (-0.28, 0.32)] {
                picture.fill(Path(roundedRect: CGRect(x: screen.midX - width / 2, y: y, width: width, height: 0.05), cornerRadius: 0.025), with: .color(.white.opacity(0.85)))
            }
        }
        let spine = CGRect(x: -0.035, y: -Self.high / 2, width: 0.07, height: Self.high)
        face.fill(Path(spine), with: .linearGradient(Gradient(colors: [.black.opacity(0.7), Color(white: 0.36), Color(white: 0.24), .black.opacity(0.7)]),
                                                     startPoint: CGPoint(x: spine.minX, y: 0), endPoint: CGPoint(x: spine.maxX, y: 0)))
        drawFingers(in: context, on: screen, camera)
    }

    private func drawFingers(in context: GraphicsContext, on screen: CGRect, _ camera: HonbakoBackSwipeCamera) {
        let half = screen.width / 2, edge = 1.36
        for (tip, y, wide, lift) in [(0.62, 0.47, 0.17, 0), (0.45 + motion.finger * half * 0.8, -0.02, 0.19, motion.lift), (0.55, 0.235, 0.19, 0)] {
            func finger(_ x: Double, _ y: Double) -> Path {
                Path(roundedRect: CGRect(x: x, y: y - wide / 2, width: edge - x, height: wide), cornerRadius: wide / 2, style: .continuous)
            }
            var shade = context
            shade.concatenate(camera.plane(Self.thick / 2))
            shade.clip(to: Path(roundedRect: Self.body, cornerRadius: Self.corner, style: .continuous))
            shade.addFilter(.blur(radius: 0.03 * camera.unit))
            shade.fill(finger(tip - 0.015 - lift * 0.05, y + 0.05 + lift * 0.06), with: .color(.black.opacity(0.4 - 0.2 * lift)))
            var hand = context
            hand.concatenate(camera.plane(Self.thick / 2 + 0.05 + lift * 0.12))
            let tone = Color(red: 0.91, green: 0.79, blue: 0.68), dim = Color(red: 0.76, green: 0.62, blue: 0.5)
            func fading(_ color: Color) -> GraphicsContext.Shading {
                .linearGradient(Gradient(stops: [.init(color: color, location: 0), .init(color: color, location: 0.35), .init(color: color.opacity(0), location: 1)]),
                                startPoint: CGPoint(x: 0.95, y: 0), endPoint: CGPoint(x: edge - 0.1, y: 0))
            }
            hand.fill(finger(tip, y), with: fading(dim))
            hand.fill(finger(tip + 0.008, y - 0.012), with: fading(tone))
            let nail = CGRect(x: tip + 0.03, y: y - 0.012 - wide * 0.29, width: wide * 0.62, height: wide * 0.58)
            hand.fill(Path(roundedRect: nail, cornerRadius: wide * 0.26, style: .continuous), with: .color(Color(red: 0.97, green: 0.89, blue: 0.82)))
        }
    }

    func drawFront(in context: GraphicsContext, _ camera: HonbakoBackSwipeCamera) {
        drawBody(in: context, camera)
        var face = context
        face.concatenate(camera.plane(Self.thick / 2))
        let screen = Self.body.insetBy(dx: Self.rim, dy: Self.rim)
        let glass = Path(roundedRect: screen, cornerRadius: Self.corner - Self.rim, style: .continuous)
        face.fill(glass, with: .color(paper))
        var pages = face
        pages.clip(to: glass)
        for side in [-1.0, 1] {
            for panel in Self.panels(side > 0 ? 0 : 1) {
                let on = CGRect(x: side > 0 ? panel.rect.minX : -panel.rect.maxX, y: panel.rect.minY, width: panel.rect.width, height: panel.rect.height)
                pages.fill(Path(on), with: .color(ink.opacity(panel.tone)))
                pages.stroke(Path(on), with: .color(ink), lineWidth: 0.012)
            }
        }
        let fold = GraphicsContext.Shading.linearGradient(Gradient(colors: [.clear, .black.opacity(0.16), .clear]), startPoint: CGPoint(x: -0.12, y: 0), endPoint: CGPoint(x: 0.12, y: 0))
        pages.fill(Path(CGRect(x: -0.12, y: -1, width: 0.24, height: 2)), with: fold)
        drawLeaf(in: context, face: pages, camera)
    }

    private func drawLeaf(in context: GraphicsContext, face: GraphicsContext, _ camera: HonbakoBackSwipeCamera) {
        guard motion.leaf > 0.002, motion.leaf < 0.998 else { return }
        let count = 24, long = 1 - Self.rim, tall = Self.high / 2 - Self.rim
        let stands = sin(motion.leaf * .pi), lag = motion.leafGoesRight ? 1.0 : -1
        var spine: [CGPoint] = [.zero]
        for index in 0..<count {
            let along = (Double(index) + 0.5) / Double(count)
            let angle = min(max((1 - motion.leaf) * .pi + lag * stands * 0.75 * (along - 0.35), 0), .pi)
            let last = spine[index]
            spine.append(CGPoint(x: last.x + cos(angle) * long / Double(count), y: last.y + sin(angle) * long / Double(count)))
        }
        let base = Self.thick / 2
        func place(_ along: Double, _ y: Double) -> CGPoint {
            let at = min(max(along / long, 0), 1) * Double(count), index = min(Int(at), count - 1), part = at - Double(index)
            let from = spine[index], to = spine[index + 1]
            return camera.point(from.x + (to.x - from.x) * part, y, base + from.y + (to.y - from.y) * part)
        }
        let reach = spine[count].x
        var shade = face
        shade.addFilter(.blur(radius: 0.05 * camera.unit))
        shade.fill(Path(CGRect(x: min(0, reach), y: -tall, width: abs(reach), height: tall * 2)), with: .color(.black.opacity(0.2 * stands)))

        func facing(_ index: Int) -> Double {
            let step = CGPoint(x: spine[index + 1].x - spine[index].x, y: spine[index + 1].y - spine[index].y)
            return (step.x * cos(camera.turn) + step.y * sin(camera.turn)) / (long / Double(count))
        }
        var parts: [Range<Int>] = []
        for index in 0..<count {
            if let last = parts.last, (facing(last.lowerBound) > 0) == (facing(index) > 0) { parts[parts.count - 1] = last.lowerBound..<index + 1 } else { parts.append(index..<index + 1) }
        }
        func near(_ part: Range<Int>) -> Double {
            let middle = spine[(part.lowerBound + part.upperBound) / 2]
            return middle.y * cos(camera.turn) - middle.x * sin(camera.turn)
        }
        func outline(_ box: CGRect, corner: Double = 0) -> Path {
            let steps = 40, xs = (0...steps).map { box.minX + box.width * Double($0) / Double(steps) }
            func inset(_ x: Double) -> Double {
                let into = x - (long - corner)
                return corner > 0 && into > 0 ? corner - (corner * corner - into * into).squareRoot() : 0
            }
            var path = Path()
            path.addLines(xs.map { place($0, box.minY + inset(min($0, long))) } + xs.reversed().map { place($0, box.maxY - inset(min($0, long))) })
            path.closeSubpath()
            return path
        }
        for part in parts.sorted(by: { near($0) < near($1) }) {
            let from = Double(part.lowerBound) / Double(count) * long, to = Double(part.upperBound) / Double(count) * long
            let sheet = outline(CGRect(x: from, y: -tall, width: to - from, height: tall * 2), corner: Self.corner - Self.rim)
            context.fill(sheet, with: .color(paper))
            var print = context
            print.clip(to: sheet)
            for panel in Self.panels(facing(part.lowerBound) > 0 ? 0 : 1) {
                let left = max(panel.rect.minX, from), right = min(panel.rect.maxX, to)
                guard left < right else { continue }
                let box = outline(CGRect(x: left, y: panel.rect.minY, width: right - left, height: panel.rect.height))
                print.fill(box, with: .color(ink.opacity(panel.tone)))
                print.stroke(box, with: .color(ink), lineWidth: 0.012 * camera.unit)
            }
            let light = part.map { Gradient.Stop(color: .black.opacity(0.24 * (1 - abs(facing($0)))), location: (Double($0 - part.lowerBound) + 0.5) / Double(part.count)) }
            context.fill(sheet, with: .linearGradient(Gradient(stops: light), startPoint: place(from, 0), endPoint: place(to, 0)))
            context.stroke(sheet, with: .color(.black.opacity(0.18)), lineWidth: 0.5)
        }
    }

    private func drawBody(in context: GraphicsContext, _ camera: HonbakoBackSwipeCamera) {
        let shape = Path(roundedRect: Self.body, cornerRadius: Self.corner, style: .continuous)
        var shadow = context
        shadow.addFilter(.blur(radius: camera.unit * 0.09))
        let ground = camera.plane(-Self.thick / 2).concatenating(CGAffineTransform(translationX: 0, y: camera.unit * 0.09))
        shadow.fill(shape.applying(ground), with: .color(.black.opacity(dark ? 0.5 : 0.28)))
        let layers = 14
        for layer in 0...layers {
            let z = Self.thick * (Double(layer) / Double(layers) - 0.5)
            context.fill(shape.applying(camera.plane(z)), with: .color(Color(white: dark ? 0.42 : 0.34)))
        }
        context.fill(shape.applying(camera.plane(Self.thick / 2)), with: .color(Color(white: dark ? 0.2 : 0.13)))
    }

    private static func circle(_ x: Double, _ y: Double, _ radius: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }

    private static func panels(_ page: Int) -> [(rect: CGRect, tone: Double)] {
        let left = 0.09, wide = 0.77, top = -high / 2 + 0.13, tall = high - 0.26, gap = 0.045
        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ tone: Double) -> (CGRect, Double) {
            (CGRect(x: left + x * wide, y: top + y * tall, width: w * wide - (x + w < 1 ? gap : 0), height: h * tall - (y + h < 1 ? gap : 0)), tone)
        }
        return page == 0
            ? [box(0, 0, 1, 0.34, 0.1), box(0, 0.34, 0.45, 0.3, 0.32), box(0.45, 0.34, 0.55, 0.3, 0), box(0, 0.64, 1, 0.36, 0.18)]
            : [box(0, 0, 0.55, 0.42, 0), box(0.55, 0, 0.45, 0.42, 0.26), box(0, 0.42, 1, 0.26, 0.12), box(0, 0.68, 0.4, 0.32, 0.34), box(0.4, 0.68, 0.6, 0.32, 0.06)]
    }
}
