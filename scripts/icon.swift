import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// The app's original gamepad mark. Draw at full resolution for the macOS icon set.
let size = 1024
let space = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: 1) }
let tile = CGPath(roundedRect: CGRect(x: 66, y: 66, width: 892, height: 892), cornerWidth: 201, cornerHeight: 201, transform: nil)
ctx.saveGState()
ctx.addPath(tile); ctx.clip()
let gradient = CGGradient(colorsSpace: space, colors: [color(0.07, 0.13, 0.18), color(0.12, 0.34, 0.34)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 560, y: 50), end: CGPoint(x: 345, y: 990), options: [.drawsAfterEndLocation, .drawsBeforeStartLocation])
ctx.restoreGState()
ctx.setLineJoin(.round); ctx.setLineCap(.round)
let pad = CGMutablePath()
pad.move(to: CGPoint(x: 340, y: 585))
pad.addQuadCurve(to: CGPoint(x: 415, y: 611), control: CGPoint(x: 370, y: 625))
pad.addQuadCurve(to: CGPoint(x: 610, y: 611), control: CGPoint(x: 512, y: 586))
pad.addQuadCurve(to: CGPoint(x: 706, y: 554), control: CGPoint(x: 683, y: 633))
pad.addQuadCurve(to: CGPoint(x: 753, y: 351), control: CGPoint(x: 752, y: 412))
pad.addQuadCurve(to: CGPoint(x: 665, y: 331), control: CGPoint(x: 751, y: 280))
pad.addLine(to: CGPoint(x: 592, y: 403)); pad.addLine(to: CGPoint(x: 428, y: 403)); pad.addLine(to: CGPoint(x: 350, y: 328))
pad.addQuadCurve(to: CGPoint(x: 269, y: 360), control: CGPoint(x: 264, y: 282))
pad.addQuadCurve(to: CGPoint(x: 320, y: 558), control: CGPoint(x: 277, y: 462))
pad.closeSubpath()
ctx.setFillColor(color(0.78, 0.98, 0.86)); ctx.addPath(pad); ctx.fillPath()
ctx.setStrokeColor(color(0.07, 0.22, 0.25)); ctx.setLineWidth(22)
for (a,b) in [(CGPoint(x: 363,y: 501),CGPoint(x: 440,y: 501)),(CGPoint(x: 401,y: 463),CGPoint(x: 401,y: 539))] {
    ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
}
ctx.setFillColor(color(0.07, 0.22, 0.25))
for (x,y) in [(633,535),(667,501),(599,501),(633,467)] {ctx.fillEllipse(in: CGRect(x: x-12, y: y-12, width: 24, height: 24))}
ctx.setStrokeColor(color(0.52,0.9,0.72)); ctx.setLineWidth(17)
ctx.move(to: CGPoint(x: 514, y: 650)); ctx.addLine(to: CGPoint(x: 514, y: 696)); ctx.addQuadCurve(to: CGPoint(x: 543, y: 727), control: CGPoint(x: 514,y:727)); ctx.addLine(to: CGPoint(x: 576,y:727)); ctx.strokePath()
func record(_ tag: String, _ bytes: Data) -> Data {
    var size = UInt32(bytes.count + 8).bigEndian
    return Data(tag.utf8) + withUnsafeBytes(of: &size) { Data($0) } + bytes
}
let master = ctx.makeImage()!
var records = Data()
for (tag, pixels) in [("icp4",16), ("icp5",32), ("icp6",64), ("ic07",128),
                       ("ic08",256), ("ic09",512), ("ic10",1024), ("ic11",32),
                       ("ic12",64), ("ic13",256), ("ic14",512)] {
    let scaled = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                           bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    scaled.interpolationQuality = .high
    scaled.draw(master, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    let png = NSMutableData()
    let out = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(out, scaled.makeImage()!, nil)
    guard CGImageDestinationFinalize(out) else { exit(1) }
    records.append(record(tag, png as Data))
}
try record("icns", records).write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
