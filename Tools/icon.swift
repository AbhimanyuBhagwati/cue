import CoreGraphics
import Foundation
import ImageIO

// Draws the icon: the grooves of a record seen close, and on its label the sign for play. The same drawing as the covers of songs that have none.
let n = 1024, s = CGFloat(n)
let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func fill(_ hex: UInt32) { c.setFillColor(CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)) }
func disc(_ p: CGPoint, _ r: CGFloat) { c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
let at = CGPoint(x: s * 0.40, y: s * 0.40)
fill(0xFFC21A); c.fill(CGRect(x: 0, y: 0, width: s, height: s))
for (i, r) in stride(from: 0.98, to: 0.34, by: -0.085).enumerated() { fill(i % 2 == 0 ? 0xFFB000 : 0xFFCB3D); disc(at, s * r) }
fill(0x1C1608); disc(at, s * 0.30)
fill(0xFFCB3D)
let t = s * 0.150, x = at.x + s * 0.018
c.setLineJoin(.round); c.setLineWidth(s * 0.035); c.setStrokeColor(CGColor(srgbRed: 1, green: 0.796, blue: 0.239, alpha: 1))
c.move(to: CGPoint(x: x - t * 0.78, y: at.y + t)); c.addLine(to: CGPoint(x: x + t * 0.98, y: at.y)); c.addLine(to: CGPoint(x: x - t * 0.78, y: at.y - t)); c.closePath(); c.drawPath(using: .fillStroke)
let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
