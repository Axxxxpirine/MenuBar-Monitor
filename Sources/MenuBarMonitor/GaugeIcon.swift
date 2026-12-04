import AppKit
import MonitorCore

/// Icône de la barre des menus : deux mini-jauges verticales, CPU puis mémoire.
enum GaugeIcon {
    enum Level { case calm, warn, alert }

    static func cpuLevel(_ load: SystemLoad) -> Level {
        load.cpu >= 0.9 ? .alert : load.cpu >= 0.7 ? .warn : .calm
    }

    static func memoryLevel(_ load: SystemLoad) -> Level {
        // macOS remplit volontiers la mémoire : la pression, et non le pourcentage, dit s'il y a saturation.
        if load.pressure == .critical { return .alert }
        if load.pressure == .warning || load.memUsed >= 0.9 { return .warn }
        return .calm
    }

    static func image(load: SystemLoad) -> NSImage {
        let levels = [cpuLevel(load), memoryLevel(load)]
        let values = [load.cpu, load.memUsed]
        let calm = levels.allSatisfy { $0 == .calm }
        let size = NSSize(width: 13, height: 16)
        let image = NSImage(size: size, flipped: false) { _ in
            let barWidth: CGFloat = 4.5, height: CGFloat = 13, gap: CGFloat = 2.5, bottom: CGFloat = 1.5
            for index in 0..<2 {
                let x = 0.75 + CGFloat(index) * (barWidth + gap)
                let frame = NSRect(x: x, y: bottom, width: barWidth, height: height)
                let color = calm ? NSColor.black : color(for: levels[index])
                let outline = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 1.5, yRadius: 1.5)
                outline.lineWidth = 1
                color.withAlphaComponent(calm ? 0.55 : 0.7).setStroke()
                outline.stroke()
                let fillHeight = max(1.5, (height - 2) * CGFloat(min(1, max(0, values[index]))))
                let fill = NSRect(x: x + 1, y: bottom + 1, width: barWidth - 2, height: fillHeight)
                color.setFill()
                NSBezierPath(roundedRect: fill, xRadius: 0.75, yRadius: 0.75).fill()
            }
            return true
        }
        // Au calme : image modèle, que macOS teinte comme les autres icônes de la barre.
        image.isTemplate = calm
        image.accessibilityDescription = description(load)
        return image
    }

    private static func color(for level: Level) -> NSColor {
        switch level {
        case .calm: return .labelColor
        case .warn: return .systemOrange
        case .alert: return .systemRed
        }
    }

    static func description(_ load: SystemLoad) -> String {
        "CPU \(Format.percent(load.cpu)), mémoire \(Format.percent(load.memUsed)), \(Format.pressure(load.pressure))"
    }
}

enum Format {
    static func percent(_ fraction: Double) -> String { "\(Int((fraction * 100).rounded())) %" }

    /// Part du Mac entier : une décimale sous 10 %, sinon un entier (« 8,3 % », « 24 % »).
    static func processCPU(_ percent: Double) -> String {
        if percent < 9.95 { return String(format: "%.1f %%", percent).replacingOccurrences(of: ".", with: ",") }
        return "\(Int(percent.rounded())) %"
    }

    static func memory(kilobytes: Int) -> String {
        let mb = Double(kilobytes) / 1024
        if mb >= 1024 { return String(format: "%.1f Go", mb / 1024).replacingOccurrences(of: ".", with: ",") }
        return "\(Int(mb.rounded())) Mo"
    }

    static func pressureShort(_ pressure: Pressure) -> String {
        switch pressure {
        case .normal: return "normale"
        case .warning: return "élevée"
        case .critical: return "critique"
        }
    }

    static func pressure(_ pressure: Pressure) -> String {
        switch pressure {
        case .normal: return "pression normale"
        case .warning: return "pression élevée"
        case .critical: return "pression critique"
        }
    }
}
