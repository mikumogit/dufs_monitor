import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 3 else {
    fputs("usage: make-icon.swift input.jpg iconset-directory\n", stderr)
    exit(1)
}

let input = URL(fileURLWithPath: arguments[1])
let iconset = URL(fileURLWithPath: arguments[2], isDirectory: true)

guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
else {
    fputs("failed to read \(input.path)\n", stderr)
    exit(1)
}

let width = image.width
let height = image.height
guard width > 0, height > 0, width == height else {
    fputs("icon source must be square\n", stderr)
    exit(1)
}

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let alpha = CGImageAlphaInfo.premultipliedLast.rawValue
let bitmapInfo = CGBitmapInfo(rawValue: alpha | CGBitmapInfo.byteOrder32Big.rawValue)

func context(side: Int) -> CGContext {
    guard let ctx = CGContext(
        data: nil,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: side * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo.rawValue
    ) else {
        fputs("failed to allocate \(side)px context\n", stderr)
        exit(1)
    }
    ctx.interpolationQuality = .high
    return ctx
}

let master = context(side: width)
master.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

guard let raw = master.data else {
    fputs("failed to read pixels\n", stderr)
    exit(1)
}
let pixels = raw.bindMemory(to: UInt8.self, capacity: width * height * 4)

func channels(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8, UInt8) {
    let offset = (y * width + x) * 4
    return (pixels[offset], pixels[offset + 1], pixels[offset + 2], pixels[offset + 3])
}

func isOutside(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> Bool {
    let mn = min(r, min(g, b))
    let mx = max(r, max(g, b))
    return mn >= 228 && Int(mx) - Int(mn) <= 28
}

var outside = [Bool](repeating: false, count: width * height)
var stack: [Int] = []
func push(_ x: Int, _ y: Int) {
    guard x >= 0, y >= 0, x < width, y < height else { return }
    let index = y * width + x
    guard !outside[index] else { return }
    let (r, g, b, _) = channels(x, y)
    guard isOutside(r, g, b) else { return }
    outside[index] = true
    stack.append(index)
}

push(0, 0)
push(width - 1, 0)
push(0, height - 1)
push(width - 1, height - 1)
while let index = stack.popLast() {
    let x = index % width
    let y = index / width
    push(x - 1, y)
    push(x + 1, y)
    push(x, y - 1)
    push(x, y + 1)
}

for index in outside.indices where outside[index] {
    let offset = index * 4
    pixels[offset] = 0
    pixels[offset + 1] = 0
    pixels[offset + 2] = 0
    pixels[offset + 3] = 0
}

guard let masterImage = master.makeImage() else {
    fputs("failed to create icon image\n", stderr)
    exit(1)
}

func write(_ image: CGImage, to url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fputs("failed to create \(url.path)\n", stderr)
        exit(1)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        fputs("failed to write \(url.path)\n", stderr)
        exit(1)
    }
}

func resized(_ side: Int) -> CGImage {
    if side == width { return masterImage }
    let ctx = context(side: side)
    ctx.draw(masterImage, in: CGRect(x: 0, y: 0, width: side, height: side))
    guard let image = ctx.makeImage() else {
        fputs("failed to resize to \(side)\n", stderr)
        exit(1)
    }
    return image
}

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

try? FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for (name, side) in sizes {
    write(resized(side), to: iconset.appendingPathComponent(name))
}
