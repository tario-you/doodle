// swift scripts/icon.swift icon.png — a pressure stroke on paper, drawn with the app's own ink.
import AppKit
import JavaScriptCore
let js = JSContext()!
js.evaluateScript(try! String(contentsOfFile: "Resources/freehand.js", encoding: .utf8))
let pts = js.evaluateScript("""
var p=[]; for (var i=0;i<=160;i++){var t=i/160; p.push(262+500*t, 512-150*Math.sin(t*3*Math.PI)*(1-t*0.25), 0.2+0.75*Math.sin(t*Math.PI));}
Array.from(inkOutline(p, 54, false, true))
""")!.toArray() as! [Double]
let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.28))
c.setFillColor(CGColor(gray: 1, alpha: 1)); c.addPath(tile); c.fillPath()
c.setShadow(offset: .zero, blur: 0, color: nil)
c.setFillColor(CGColor(srgbRed: 0.12, green: 0.48, blue: 0.95, alpha: 1))
let n = pts.count / 2
func p(_ i: Int) -> CGPoint { CGPoint(x: pts[2 * (i % n)], y: 1024 - pts[2 * (i % n) + 1]) }
func mid(_ i: Int) -> CGPoint { CGPoint(x: (p(i).x + p(i + 1).x) / 2, y: (p(i).y + p(i + 1).y) / 2) }
c.move(to: mid(0)); for i in 1...n { c.addQuadCurve(to: mid(i), control: p(i)) }; c.fillPath()
try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
