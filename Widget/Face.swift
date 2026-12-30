import SwiftUI
import WidgetKit

struct LakeBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors:[Color(red:0.1,green:0.25,blue:0.3),ink,OrbitPalette.canvas],startPoint:.topTrailing,endPoint:.bottomLeading)
            Canvas { g,size in
                g.scaleBy(x:size.width/320,y:size.height/160)
                for i in 0..<14 {
                    let n = Double(i)
                    let y = n*13-10
                    let x = 160+118*sin(7.8*n)
                    var p = Path()
                    p.move(to:CGPoint(x:-40,y:y))
                    p.addCurve(to:CGPoint(x:360,y:y-7),control1:CGPoint(x:130,y:y+40*cos(n)),control2:CGPoint(x:160,y:y-52*sin(n)))
                    p.addCurve(to:CGPoint(x:-40,y:y),control1:CGPoint(x:140,y:y-48*sin(n)+18),control2:CGPoint(x:110,y:y+39*cos(n)+6))
                    let hue = i%2 == 0 ? sky.opacity(0.26) : Color.black.opacity(0.55)
                    g.fill(p,with:.linearGradient(Gradient(colors:[.clear,hue,.clear]),startPoint:CGPoint(x:x-146,y:y),endPoint:CGPoint(x:x+146,y:y)))
                }
            }.blur(radius:2)
        }
    }
}

struct SwanFace: View {
    enum Layer { case normal, still, clock }
    var summary:SwanSummary?
    let wide:Bool
    let date:Date
    var layer:Layer = .normal
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:4) {
                VStack(alignment:.leading,spacing:2) {
                    Text("Pulse").font(.caption.weight(.medium))
                    HStack(alignment:.firstTextBaseline,spacing:4) {
                        Text(summary?.pulse.last?.formatted() ?? "—").font(.system(.largeTitle,design:.serif))
                        Text("bpm").font(.caption)
                    }
                    if summary?.pulse.last == nil { Text("Open Swan").font(.caption) }
                }.layoutPriority(1).opacity(layer == .clock ? 0 : 1)
                Spacer(minLength:0)
                Group {
                    if layer == .still {
                        Color.clear
                    } else if #available(iOS 18.0,*), layer == .clock, let bird = clockImage() {
                        Image(decorative:bird,scale:1.5).resizable().widgetAccentedRenderingMode(.fullColor)
                    } else {
                        LakeSwan(snapshot:date)
                    }
                }.frame(width:wide ? 92 : 61,height:wide ? 92 : 66)
                if wide {
                    Spacer(minLength:4)
                    VStack(alignment:.trailing,spacing:9) {
                        Label(summary?.steps?.formatted() ?? "—",systemImage:"figure.walk")
                            .accessibilityLabel("Steps today, "+(summary?.steps?.formatted() ?? "unavailable"))
                        Label(summary?.sleep.map { "\($0/60)h \($0%60)m" } ?? "—",systemImage:"moon.stars")
                            .accessibilityLabel("Last night, "+(summary?.sleep.map { "\($0) minutes" } ?? "unavailable"))
                    }.font(.subheadline.weight(.medium)).monospacedDigit().layoutPriority(1).opacity(layer == .clock ? 0 : 1)
                }
            }
            if !type.isAccessibilitySize, let samples = summary?.pulse, samples.count > 1 {
                HStack(spacing:4) {
                    Text("Last \(samples.count) readings")
                    if wide {
                        Spacer(minLength:2)
                        Text("\(samples.min()!)–\(samples.max()!) bpm").monospacedDigit()
                    }
                }.font(.caption).foregroundStyle(.white.opacity(0.86))
                    .frame(maxWidth:.infinity,alignment:.leading).opacity(layer == .clock ? 0 : 1)
                Canvas { g,size in
                    let low = samples.min()!, high = samples.max()!
                    let spread = Double(max(6,high-low))
                    let points = samples.enumerated().map { index,n in
                        let x = 3+(size.width-6)*Double(index)/Double(samples.count-1)
                        let y = size.height/2-(size.height-8)*(Double(n)-Double(low+high)/2)/spread
                        return CGPoint(x:x,y:y)
                    }
                    var line = Path()
                    line.move(to:points[0])
                    for (a,b) in zip(points,points.dropFirst()) {
                        let mid = (a.x+b.x)/2
                        line.addCurve(to:b,control1:CGPoint(x:mid,y:a.y),control2:CGPoint(x:mid,y:b.y))
                    }
                    g.stroke(line,with:.color(.white),lineWidth:1.5)
                    for (i,point) in points.enumerated() {
                        let r:CGFloat = i == points.count-1 ? 3 : 1.65
                        g.fill(Path(ellipseIn:CGRect(x:point.x-r,y:point.y-r,width:2*r,height:2*r)),with:.color(.white))
                    }
                }.opacity(layer == .clock ? 0 : 1).frame(minHeight:15,maxHeight:36).accessibilityLabel("Pulse from oldest to newest. The larger dot is the latest reading.")
            }
        }
        .lineLimit(1).minimumScaleFactor(0.65)
        .padding(15).frame(maxWidth:.infinity,maxHeight:.infinity)
        .foregroundStyle(.white).privacySensitive()
    }

    @MainActor private func clockImage() -> CGImage? {
        let renderer = ImageRenderer(content:LakeSwan(snapshot:date)
            .frame(width:wide ? 92 : 61,height:wide ? 92 : 66)
            .environment(\.colorScheme,.dark))
        renderer.scale = 1.5
        return renderer.cgImage
    }
}
