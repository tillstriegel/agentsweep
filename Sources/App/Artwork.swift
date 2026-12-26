import AppKit

enum Artwork {
    static func image(size: CGFloat, template: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.saveGState()
            defer { context.restoreGState() }
            context.scaleBy(x: bounds.width / 100, y: bounds.height / 100)
            if !template {
                let box = CGRect(x: 6, y: 6, width: 88, height: 88)
                let path = CGPath(roundedRect: box, cornerWidth: 21, cornerHeight: 21, transform: nil)
                context.addPath(path)
                context.clip()
                let colors = [CGColor(red: 0.13, green: 0.78, blue: 0.65, alpha: 1),
                              CGColor(red: 0.015, green: 0.42, blue: 0.40, alpha: 1)]
                if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                             colors: colors as CFArray, locations: [0, 1]) {
                    context.drawLinearGradient(gradient, start: CGPoint(x: 20, y: 6),
                                               end: CGPoint(x: 65, y: 92),
                                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                context.addPath(path)
                context.setLineWidth(1.5)
                context.setStrokeColor(CGColor(gray: 1, alpha: 0.3))
                context.strokePath()
                context.translateBy(x: 17, y: 15)
                context.scaleBy(x: 0.68, y: 0.68)
            }
            let ink = CGColor(gray: template ? 0 : 1, alpha: 1)
            context.setFillColor(ink)
            context.setStrokeColor(ink)
            context.setLineCap(.round)
            context.setLineWidth(template ? 12 : 10)
            context.move(to: CGPoint(x: 58, y: 43))
            context.addLine(to: CGPoint(x: 85, y: 10))
            context.strokePath()

            context.move(to: CGPoint(x: 28, y: 53))
            context.addQuadCurve(to: CGPoint(x: 48, y: 31), control: CGPoint(x: 37, y: 31))
            context.addLine(to: CGPoint(x: 69, y: 48))
            context.addQuadCurve(to: CGPoint(x: 67, y: 65), control: CGPoint(x: 73, y: 55))
            context.closePath()
            context.fillPath()
            context.move(to: CGPoint(x: 25, y: 59))
            context.addLine(to: CGPoint(x: 65, y: 71))
            context.addQuadCurve(to: CGPoint(x: 53, y: 91), control: CGPoint(x: 61, y: 84))
            context.addQuadCurve(to: CGPoint(x: 8, y: 79), control: CGPoint(x: 22, y: 94))
            context.addQuadCurve(to: CGPoint(x: 25, y: 59), control: CGPoint(x: 20, y: 72))
            context.fillPath()

            func sparkle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                context.move(to: CGPoint(x: x, y: y - r))
                for (dx, dy) in [(r, 0), (0, r), (-r, 0), (0, -r)] {
                    context.addQuadCurve(to: CGPoint(x: x + dx, y: y + dy), control: CGPoint(x: x, y: y))
                }
                context.fillPath()
            }
            sparkle(20, 23, 18)
            sparkle(85, 68, 13)
            return true
        }
        image.isTemplate = template
        return image
    }
}
