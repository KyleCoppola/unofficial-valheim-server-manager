import AppKit
import Foundation

@main enum GenerateAppIcon {
    static func bitmap(size: Int, menu: Bool = false) -> NSBitmapImageRep {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let n = CGFloat(size)
        if menu {
            NSColor.white.setFill()
            NSBezierPath(rect: NSRect(x: 0, y: 0, width: n, height: n)).fill()
            UVSMBrandMark.draw(in: NSRect(x: n * 0.06, y: n * 0.06, width: n * 0.88, height: n * 0.88), color: .black)
        } else {
            let tile = NSRect(x: n * 0.07, y: n * 0.07, width: n * 0.86, height: n * 0.86)
            let path = NSBezierPath(roundedRect: tile, xRadius: n * 0.19, yRadius: n * 0.19)
            let gradient = NSGradient(starting: NSColor(srgbRed: 0.13, green: 0.19, blue: 0.23, alpha: 1),
                                      ending: NSColor(srgbRed: 0.045, green: 0.065, blue: 0.09, alpha: 1))!
            gradient.draw(in: path, angle: 90)
            NSColor(srgbRed: 0.3, green: 0.37, blue: 0.42, alpha: 0.45).setStroke()
            path.lineWidth = max(1, n * 0.003); path.stroke()
            UVSMBrandMark.draw(in: NSRect(x: n * 0.22, y: n * 0.2, width: n * 0.56, height: n * 0.60),
                               color: NSColor(srgbRed: 0.98, green: 0.7, blue: 0.3, alpha: 1))
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }
    static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let output = root.appendingPathComponent(".build/uvsm-icon/UVSM.iconset")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        for points in [16, 32, 128, 256, 512] {
            for factor in [1, 2] {
                let suffix = factor == 2 ? "@2x" : ""
                let data = bitmap(size: points * factor).representation(using: .png, properties: [:])!
                try data.write(to: output.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
            }
        }
        try bitmap(size: 1024).representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(".build/uvsm-icon/AppIcon-preview.png"))
        try bitmap(size: 256, menu: true).representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(".build/uvsm-icon/MenuMark-preview.png"))
    }
}
