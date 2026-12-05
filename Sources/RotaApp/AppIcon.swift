import AppKit
import SwiftUI

/// rota's mark: a ring that turns back on itself, the shift handed round. Drawn in code so the menu bar
/// item, the app icon and the spinner share one shape.
enum RotaMark {
    /// Draws the ring centered in `rect`, `turn` (0–1) clockwise from its resting angle.
    static func draw(in rect: CGRect, lineWidth: CGFloat, turn: Double = 0, color: NSColor = .black) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: rect.midX, y: rect.midY)
        context.rotate(by: -turn * 2 * .pi)
        let radius = min(rect.width, rect.height) / 2 - lineWidth * 1.8
        // An open ring from the top round to the right, counter-clockwise in a y-up context, with a gap at the top right.
        let start: CGFloat = 75 * .pi / 180, end: CGFloat = 15 * .pi / 180 + 2 * .pi
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(lineWidth)
        context.setLineCap(.butt)
        context.addArc(center: .zero, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        context.strokePath()
        // The arrowhead sits on the ring's open end and points along the turn.
        let base = CGPoint(x: cos(end) * radius, y: sin(end) * radius)
        let along = CGPoint(x: -sin(end), y: cos(end))
        let out = CGPoint(x: cos(end), y: sin(end))
        let size = lineWidth * 1.9
        context.setFillColor(color.cgColor)
        context.move(to: CGPoint(x: base.x + along.x * size * 1.15, y: base.y + along.y * size * 1.15))
        context.addLine(to: CGPoint(x: base.x + out.x * size, y: base.y + out.y * size))
        context.addLine(to: CGPoint(x: base.x - out.x * size, y: base.y - out.y * size))
        context.closePath()
        context.fillPath()
        context.restoreGState()
    }
}

/// The app icon: the white mark on an ink squircle, in the system's monochrome.
struct AppIconView: View {
    var body: some View {
        GeometryReader { geometry in
            let s = geometry.size.width
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.225, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.2), Color(white: 0.05)], startPoint: .top, endPoint: .bottom))
                    .padding(s * 0.1)
                    .shadow(color: .black.opacity(0.25), radius: s * 0.02, y: s * 0.012)
                Image(nsImage: AppIcon.markImage(size: s * 0.5, lineWidth: s * 0.05, color: .white))
            }
            .frame(width: s, height: s)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

@MainActor
enum AppIcon {
    static func image(size: CGFloat) -> NSImage? {
        let renderer = ImageRenderer(content: AppIconView().frame(width: size, height: size))
        renderer.scale = 1
        return renderer.nsImage
    }

    static func markImage(size: CGFloat, lineWidth: CGFloat, color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            RotaMark.draw(in: rect, lineWidth: lineWidth, color: color)
            return true
        }
    }

    /// Writes an .iconset folder for `iconutil`.
    static func writeIconset(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for base in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let pixels = CGFloat(base * scale)
                guard let image = image(size: pixels), let tiff = image.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
                let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
                try? png.write(to: folder.appendingPathComponent(name))
            }
        }
    }
}

/// The menu bar item as one template image, so macOS tints it for light and dark menu bars and for the
/// highlighted state: the mark, and beside it the signed-in account's 5H percent.
@MainActor
enum MenuBarImage {
    static let height: CGFloat = 18
    static let iconSize: CGFloat = 18

    static func icon(turn: Double = 0, dot: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: iconSize, height: height), flipped: false) { rect in
            RotaMark.draw(in: rect, lineWidth: 1.6, turn: turn)
            if dot { drawDot(iconRect: rect) }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "rota"
        return image
    }

    static let resting = icon()
    static let restingWithDot = icon(dot: true)

    /// The problem dot: a small filled circle at the mark's top right with a clear ring around it, so it reads by its
    /// shape in a monochrome template image (no color, docs/specs/rota-keeper/spec.md).
    static func drawDot(iconRect rect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let center = CGPoint(x: rect.maxX - 2.5, y: rect.maxY - 2.5)
        context.saveGState()
        context.setBlendMode(.clear)
        context.fillEllipse(in: CGRect(x: center.x - 3.6, y: center.y - 3.6, width: 7.2, height: 7.2))
        context.setBlendMode(.normal)
        context.setFillColor(NSColor.black.cgColor)
        context.fillEllipse(in: CGRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5))
        context.restoreGState()
    }

    /// Frames of the turning mark, one full turn. `MenuBarExtra` flattens a label into one still image,
    /// so the label swaps these images instead of animating.
    static let spinnerFrameCount = 12
    static let spinner: [NSImage] = (0..<spinnerFrameCount).map { icon(turn: Double($0) / Double(spinnerFrameCount)) }

    /// The mark and a percent; a dimmed percent is drawn at lower opacity, which a template image keeps.
    static func usage(_ text: String, dimmed: Bool, dot: Bool = false) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black.withAlphaComponent(dimmed ? 0.45 : 1)]
        let string = NSAttributedString(string: text, attributes: attributes)
        let gap: CGFloat = 3
        let width = ceil(iconSize + gap + string.size().width)
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            RotaMark.draw(in: CGRect(x: 0, y: 0, width: iconSize, height: height), lineWidth: 1.6)
            if dot { drawDot(iconRect: CGRect(x: 0, y: 0, width: iconSize, height: height)) }
            let size = string.size()
            string.draw(at: CGPoint(x: iconSize + gap, y: (rect.height - size.height) / 2 + 0.5))
            return true
        }
        image.isTemplate = true
        return image
    }
}
