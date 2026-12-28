import Foundation
import CoreGraphics
import ImageIO

// Render the full-bleed mark at native asset size. iOS applies the corner mask.
let size = 1024
let space = CGColorSpace(name:CGColorSpace.sRGB)!
let c = CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:size*4,
                  space:space,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ rgb:Int,_ alpha:CGFloat=1) -> CGColor {
    CGColor(colorSpace:space,components:[CGFloat(rgb >> 16)/255,CGFloat((rgb >> 8)&255)/255,CGFloat(rgb&255)/255,alpha])!
}
func gradient(_ colors:[CGColor]) -> CGGradient {
    CGGradient(colorsSpace:space,colors:colors as CFArray,locations:nil)!
}
func pool(_ x:CGFloat,_ y:CGFloat,_ r:CGFloat,_ rgb:Int,_ strength:CGFloat) {
    let p = CGPoint(x:x,y:y)
    c.drawRadialGradient(gradient([color(rgb,strength),color(rgb,0)]),startCenter:p,startRadius:0,endCenter:p,endRadius:r,options:[])
}
let rect = CGRect(x:0,y:0,width:1024,height:1024)
c.setFillColor(color(0x040920))
c.fill(rect)
pool(92,890,880,0x097a91,0.88)
pool(830,12,790,0x6953ce,0.85)
pool(532,512,480,0x030c1c,0.97)
let ring = rect.insetBy(dx:179,dy:179)
let hole = rect.insetBy(dx:298,dy:298)
c.saveGState()
c.setShadow(offset:.zero,blur:74,color:color(0x6beaff,0.58))
c.setLineWidth(74)
c.setStrokeColor(color(0x6beaff))
c.strokeEllipse(in:rect.insetBy(dx:240,dy:240))
c.restoreGState()
c.saveGState()
c.addEllipse(in:ring)
c.addEllipse(in:hole)
c.clip(using:.evenOdd)
c.drawLinearGradient(gradient([color(0xf3ffff),color(0x77ffe1),color(0x1dafcd),color(0xa095ff),color(0xffedff)]),start:CGPoint(x:300,y:838),end:CGPoint(x:760,y:180),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
pool(290,335,225,0xdefaff,0.92)
pool(784,580,190,0x4841bf,0.57)
c.setStrokeColor(color(0xffffff,0.7))
c.setLineWidth(9)
c.strokeEllipse(in:ring)
c.strokeEllipse(in:hole)
c.restoreGState()
let orb = CGRect(x:628,y:630,width:192,height:192)
c.setFillColor(color(0x081934))
c.fillEllipse(in:orb.insetBy(dx:-28,dy:-28))
c.addEllipse(in:orb)
c.clip()
c.drawLinearGradient(gradient([color(0xffffff),color(0xc1fffa),color(0x6bb3ff)]),start:CGPoint(x:700,y:794),end:CGPoint(x:762,y:636),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
let url = URL(fileURLWithPath:"Orbit/Assets.xcassets/AppIcon.appiconset/Orbit.png")
let out = CGImageDestinationCreateWithURL(url as CFURL,"public.png" as CFString,1,nil)!
CGImageDestinationAddImage(out,c.makeImage()!,nil)
precondition(CGImageDestinationFinalize(out))
try Data(contentsOf:url).write(to:URL(fileURLWithPath:"Orbit/Assets.xcassets/OrbitMark.imageset/Orbit.png"),options:.atomic)
