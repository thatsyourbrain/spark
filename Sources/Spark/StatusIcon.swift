import AppKit

/// The menu bar icon: a solid brain with Spark's sparkle cut out of it.
enum StatusIcon {
    static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { rect in
            guard let brain = symbol("brain.fill", size: 14, weight: .regular),
                  let spark = symbol("sparkle", size: 10, weight: .black) else { return false }
            let base = NSRect(x: rect.midX - brain.size.width / 2, y: rect.midY - brain.size.height / 2,
                              width: brain.size.width, height: brain.size.height)
            // Smear the brain outward a little to close its groove lines into one silhouette.
            for i in 0..<16 {
                let angle = Double(i) / 16 * 2 * .pi
                brain.draw(in: base.offsetBy(dx: 0.9 * cos(angle), dy: 0.9 * sin(angle)))
            }
            brain.draw(in: base)
            let cut = NSRect(x: base.midX - spark.size.width / 2, y: base.midY - spark.size.height / 2,
                             width: spark.size.width, height: spark.size.height)
            spark.draw(in: cut, from: .zero, operation: .destinationOut, fraction: 1)
            return true
        }
        image.isTemplate = true   // follows the menu bar's light/dark tint
        image.accessibilityDescription = "Spark"
        return image
    }()

    private static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight))
    }
}
