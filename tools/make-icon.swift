// Vẽ icon app ra thư mục .iconset: swift tools/make-icon.swift <AppIcon.iconset>
// Chữ "E" nằm ngửa thành khay, thanh giữa là mũi tên tải xuống. Nền giống VnExpress GIF Maker.
import AppKit

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}

func draw(_ c: CGContext, scale k: CGFloat) {
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    c.saveGState()
    c.setShadow(offset: .init(width: 0, height: -14 * k), blur: 28 * k, color: rgb(0, 0.35))
    c.addPath(shape); c.setFillColor(rgb(0x9F224E)); c.fillPath()
    c.restoreGState()
    c.saveGState()
    c.addPath(shape); c.clip()
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [rgb(0xC0305F), rgb(0x9F224E), rgb(0x7E1739)] as CFArray, locations: [0, 0.55, 1])!
    c.drawLinearGradient(g, start: .init(x: 0, y: tile.maxY), end: .init(x: 0, y: tile.minY), options: [])
    c.restoreGState()

    c.setFillColor(rgb(0xFFFFFF))
    let t: CGFloat = 88, left: CGFloat = 272, right: CGFloat = 752, bottom: CGFloat = 272
    c.fill(CGRect(x: left, y: bottom, width: right - left, height: t))        // sống chữ E
    c.fill(CGRect(x: left, y: bottom, width: t, height: 262))                 // hai thanh ngoài
    c.fill(CGRect(x: right - t, y: bottom, width: t, height: 262))
    c.fill(CGRect(x: 512 - t / 2, y: 540, width: t, height: 220))             // thanh giữa: thân mũi tên
    c.move(to: .init(x: 512 - 124, y: 560)); c.addLine(to: .init(x: 512 + 124, y: 560)); c.addLine(to: .init(x: 512, y: 412))
    c.closePath(); c.fillPath()
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
        draw(c, scale: CGFloat(px) / 1024)  // bóng tính theo pixel, không theo tỉ lệ vẽ
        let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        try png.write(to: out.appendingPathComponent("icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"))
    }
}
