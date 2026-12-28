import SwiftUI
import AppKit

// Compile alongside Colors, Components and Typography to use the exact in-app artwork.
@main struct LakeIcon {
    @MainActor static func main() throws {
        let drawing = Canvas { g,size in
            g.scaleBy(x:6.4,y:6.4)
            let field = Path(CGRect(x:0,y:0,width:160,height:160))
            g.fill(field,with:.linearGradient(Gradient(colors:[Color(red:0.17,green:0.36,blue:0.39),ink,OrbitPalette.canvas]),startPoint:.zero,endPoint:CGPoint(x:60,y:170)))
            for i in 0..<5 {
                let r = 37+CGFloat(i)*14
                let oval = Path(ellipseIn:CGRect(x:63-r,y:117-r*0.58,width:2*r,height:r*1.16))
                g.stroke(oval,with:.linearGradient(Gradient(colors:[.clear,aqua.opacity(0.42),.clear,sky.opacity(0.48),.clear]),startPoint:CGPoint(x:6,y:110),endPoint:CGPoint(x:148,y:126)),lineWidth:1)
            }
            g.translateBy(x:80,y:80)
            g.rotate(by:.degrees(26))
            g.translateBy(x:-80,y:-84)
            LakeSwan.draw(&g)
        }.frame(width:1024,height:1024)
        let renderer = ImageRenderer(content:drawing)
        renderer.isOpaque = true
        guard let image = renderer.cgImage, let data = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
    }
}
