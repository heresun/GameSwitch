// 生成 App 图标：swift Tools/make-icon.swift <输出.png>
import AppKit

let size = 1024
let space = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
}

// 底板：深色圆角方块
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil))
ctx.clip()
let gradient = CGGradient(colorsSpace: space, colors: [color(0x232a3d), color(0x0a0c12)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
// 中心一点绿色辉光
let glow = CGGradient(colorsSpace: space, colors: [color(0x35e08a, 0.28), color(0x35e08a, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 512), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 512), endRadius: 420, options: [])
ctx.restoreGState()

// 手柄：一条粗的圆头弧线当机身，没有任何尖角
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.setStrokeColor(color(0xf2f5fa))
ctx.setLineWidth(210)
ctx.move(to: CGPoint(x: 270, y: 410))
ctx.addCurve(to: CGPoint(x: 754, y: 410), control1: CGPoint(x: 230, y: 720), control2: CGPoint(x: 794, y: 720))
ctx.strokePath()

// 左侧十字键：两条圆头短线
ctx.setStrokeColor(color(0x161a26))
ctx.setLineWidth(40)
let pad = CGPoint(x: 340, y: 585)
ctx.move(to: CGPoint(x: pad.x - 46, y: pad.y))
ctx.addLine(to: CGPoint(x: pad.x + 46, y: pad.y))
ctx.move(to: CGPoint(x: pad.x, y: pad.y - 46))
ctx.addLine(to: CGPoint(x: pad.x, y: pad.y + 46))
ctx.strokePath()

// 右侧两个按键
ctx.setFillColor(color(0x35e08a))
ctx.fillEllipse(in: CGRect(x: 650 - 32, y: 558 - 32, width: 64, height: 64))
ctx.setFillColor(color(0xff5a3c))
ctx.fillEllipse(in: CGRect(x: 718 - 32, y: 612 - 32, width: 64, height: 64))

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
