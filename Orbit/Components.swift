import SwiftUI

struct AdaptiveRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content
    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment:.leading,spacing:6))
            : AnyLayout(HStackLayout(spacing:spacing))
        layout { content }
    }
}

struct ReadingRow: View {
    let title: String
    let value: String
    let symbol: String
    let accent: Color
    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        HStack(spacing:12) {
            if !size.isAccessibilitySize {
                Image(systemName:symbol).font(.headline)
                    .foregroundStyle(accent).frame(width:30,height:30)

                    .accessibilityHidden(true)
            }
            AdaptiveRow {
                Text(title).font(.body)
                if !size.isAccessibilitySize { Spacer(minLength:0) }
                Text(value).font(.rowValue).monospacedDigit()
            }.frame(maxWidth:.infinity,alignment:.leading)
            Image(systemName:"chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
        }.padding(.vertical,8).frame(minHeight:52).contentShape(Rectangle())
            .accessibilityElement(children:.combine)
    }
}

extension View {
    func panel(_ accent: Color = .white) -> some View {
        padding(.horizontal,6).padding(.top,24)
            .frame(maxWidth:.infinity,alignment:.leading)
            .overlay(alignment:.top) { Waterline().stroke(accent.opacity(0.36),lineWidth:0.8).frame(height:12).accessibilityHidden(true) }
    }
}

private struct OrbitGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    let accent: Color
    var interactive = false
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if solid || contrast == .increased {
            content.background(OrbitPalette.surface,in:shape)
                .overlay(shape.strokeBorder(.white.opacity(0.45),lineWidth:1).allowsHitTesting(false))
        } else {
            content.background {
                let wash = LinearGradient(colors:[accent.opacity(0.11),ink.opacity(0.22),ink.opacity(0.36)],
                                          startPoint:.topLeading,endPoint:.bottomTrailing)
                if #available(iOS 26,macOS 26,*) {
                    shape.fill(wash)
                        .glassEffect(.clear.tint(ink.opacity(0.21)).interactive(interactive),in:shape)
                } else {
                    shape.fill(.thinMaterial).overlay(shape.fill(wash))
                }
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors:[.white.opacity(0.5),.white.opacity(0.08),.white.opacity(0.28)],
                    startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:0.85).allowsHitTesting(false)
            }
            .shadow(color:.black.opacity(0.13),radius:10,y:5)
        }
    }
}

struct GlassSelector<Option:Hashable>: View {
    let items:[Option]
    @Binding var selection:Option
    let accent:Color
    let title:(Option)->String
    @Namespace private var lens
    @Environment(\.accessibilityReduceMotion) private var still
    var body:some View {
        HStack(spacing:0) {
            ForEach(items,id:\.self) { item in
                let selected = item == selection
                Button { selection = item } label: {
                    Text(title(item))
                        .font(.subheadline.weight(selected ? .semibold : .medium))
                        .foregroundStyle(.primary.opacity(selected ? 1 : 0.70))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal,5)
                        .frame(maxWidth:.infinity,minHeight:44)
                        .contentShape(Rectangle())
                        .background {
                            if selected {
                                Capsule().fill(.white.opacity(0.15))
                                    .overlay(Capsule().strokeBorder(.white.opacity(0.28),lineWidth:0.75))
                                    .matchedGeometryEffect(id:"active",in:lens)
                            }
                        }
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(4)
            .modifier(OrbitGlass(shape:Capsule(),accent:accent,interactive:true))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .animation(still ? nil : .spring(duration:0.38,bounce:0.14),value:selection)
            .sensoryFeedback(.selection,trigger:selection)
    }
}

// An overhead drawing, in a 160 by 180 coordinate space. The wake expands
// independently so the silhouette stays sharp at any display scale.
struct SwanTime {
    let hour: Double
    let minute: Double

    init(_ date: Date, calendar: Calendar = .autoupdatingCurrent) {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let minutes = Double(parts.minute ?? 0) + Double(parts.second ?? 0) / 60
        hour = Double((parts.hour ?? 0) % 12) * 30 + minutes / 2
        minute = minutes * 6
    }
}

struct LakeSwan: View {
    // WidgetKit supplies the date for each snapshot. The app animates live.
    var snapshot: Date? = nil
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase
    var body: some View {
        Group {
            if let snapshot {
                bird(at:snapshot)
            } else if still {
                TimelineView(.everyMinute) { tick in bird(at:tick.date) }
            } else {
                TimelineView(.animation(minimumInterval:1/18,paused:phase != .active)) { tick in
                    bird(at:tick.date)
                }
            }
        }.allowsHitTesting(false)
    }

    // The tip travels 75 units from center and its waves extend another 40.
    // Give Canvas room beyond the 87-unit half-frame without shrinking the bird.
    private let rippleMargin: CGFloat = 32

    private func bird(at date:Date) -> some View {
        let time = SwanTime(date)
        return Canvas { g,size in
                let t = still || snapshot != nil ? 0 : date.timeIntervalSinceReferenceDate
                let k = (min(size.width,size.height) - 2*rippleMargin)/174
                g.translateBy(x:size.width/2,y:size.height/2)
                g.scaleBy(x:k,y:k)
                g.translateBy(x:1.4*sin(t*0.48),y:1.7*cos(t*0.56))
                for i in 0..<60 where snapshot == nil || i % 5 == 0 {
                    var tick = g
                    tick.rotate(by:.degrees(Double(i)*6))
                    let hour = i % 5 == 0
                    let length:CGFloat = hour ? (i % 15 == 0 ? 9 : 6) : 2
                    var path = Path()
                    path.move(to:CGPoint(x:0,y:-96))
                    path.addLine(to:CGPoint(x:0,y:-96+length))
                    tick.stroke(path,with:.color(.white.opacity(hour ? 0.89 : 0.36)),style:StrokeStyle(lineWidth:hour ? 2.2 : 1.1,lineCap:.round))
                }
                let bearing = time.minute * .pi / 180
                let tip = CGPoint(x:75*sin(bearing),y:-75*cos(bearing))
                for i in 0..<4 {
                    var wave = g
                    let u = (t/12+Double(i)/4).truncatingRemainder(dividingBy:1)
                    let r = 4+36*u
                    wave.opacity = 0.32*sin(u * .pi)
                    let oval = Path(ellipseIn:CGRect(x:tip.x-r,y:tip.y-r*0.65,width:2*r,height:1.3*r))
                    wave.stroke(oval,with:.color(.white),lineWidth:0.75)
                }
                // The artwork faces down. Rotate the breast to the hour, then
                // articulate the neck in that local coordinate system.
                g.rotate(by:.degrees(time.hour-180))
                for i in 0..<4 {
                    var wake = g
                    let u = (t/16+Double(i)/4).truncatingRemainder(dividingBy:1)
                    wake.opacity = 0.42*sin(u * .pi)
                    let r = 44+u*38
                    let path = Path(ellipseIn:CGRect(x:-r,y:-1.31*r,width:2*r,height:2.62*r))
                    wake.stroke(path,with:.linearGradient(Gradient(colors:[.clear,sky.opacity(0.68),.clear,.white.opacity(0.4),.clear]),startPoint:CGPoint(x:0,y:-r),endPoint:CGPoint(x:0,y:r)),lineWidth:1.15)
                }
                // Match the two clock directions with crests just beyond the
                // breast and the beak. The shorter crest follows the minute.
                func crest(_ layer:GraphicsContext, distance:CGFloat, halfWidth:CGFloat) {
                    var arc = Path()
                    arc.move(to:CGPoint(x:-halfWidth,y:distance-3))
                    arc.addQuadCurve(to:CGPoint(x:halfWidth,y:distance-3),control:CGPoint(x:0,y:distance+3))
                    layer.stroke(arc,with:.linearGradient(Gradient(colors:[.clear,.white,.clear]),
                        startPoint:CGPoint(x:-halfWidth,y:distance),endPoint:CGPoint(x:halfWidth,y:distance)),lineWidth:snapshot == nil ? 2 : 3.8)
                }
                // When the hands meet, lift both arcs over the silhouette.
                let alignment = max(0,cos((time.minute-time.hour) * .pi/180))
                let overlap = CGFloat(pow(alignment,12))
                crest(g,distance:62.5 + 20*overlap,halfWidth:15)
                var minute = g
                minute.rotate(by:.degrees(time.minute-time.hour))
                crest(minute,distance:82 + 12*overlap,halfWidth:12)
                g.translateBy(x:-80,y:-90)
                Self.draw(&g,turn:time.minute-time.hour)
        }
        .padding(-rippleMargin)
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("Swan clock")
        .accessibilityValue(date.formatted(date:.omitted,time:.shortened))
        .accessibilityHint("The breast points to the hour and the beak points to the minute.")
    }

    static func draw(_ context:inout GraphicsContext, turn:Double? = nil) {
        var g = context
        if turn != nil {
            g.translateBy(x:0,y:12.6)
            g.scaleBy(x:1,y:0.86)
        }
        let cream = OrbitPalette.ivory
        let shade = Color(red:0.68,green:0.70,blue:0.67)
        func p(_ x:Double,_ y:Double)->CGPoint { CGPoint(x:x,y:y) }
        // Each group after the first point is a cubic curve.
        func form(_ a:[Double]) -> Path {
            var path = Path()
            path.move(to:p(a[0],a[1]))
            for j in stride(from:2,to:a.count-5,by:6) {
                path.addCurve(to:p(a[j+4],a[j+5]),control1:p(a[j],a[j+1]),control2:p(a[j+2],a[j+3]))
            }
            path.closeSubpath()
            return path
        }
        func paint(_ shape:Path,_ colors:[Color],_ from:CGPoint,_ to:CGPoint) {
            g.fill(shape,with:.linearGradient(Gradient(colors:colors),startPoint:from,endPoint:to))
        }
        let body = form([74,10, 80,37,119,44,120,96, 122,131,104,146,83,147, 53,148,38,124,40,92, 42,59,73,38,74,10])
        g.drawLayer { layer in
            layer.addFilter(.blur(radius:5))
            layer.translateBy(x:-5,y:7)
            layer.fill(body,with:.color(.black.opacity(0.65)))
        }
        paint(body,[shade,cream,.white,cream,shade],p(43,91),p(123,80))
        for side in [false,true] {
            var wing = g
            if side { wing.translateBy(x:160,y:0); wing.scaleBy(x:-1,y:1) }
            let plume = form([72,23, 69,48,40,49,39,92, 38,112,50,132,64,135, 51,109,77,83,72,23])
            wing.fill(plume,with:.linearGradient(Gradient(colors:[.white,cream,shade.opacity(0.64)]),startPoint:p(48,52),endPoint:p(69,124)))
            for i in 0..<6 {
                let y = 39+Double(i)*7
                let x = 67-Double(i)*3
                wing.fill(form([x,y, x-5,y+17,37,y+24,42,y+41, 42,y+29,x,y+15,x,y]),
                          with:.color(.white.opacity(0.53)))
            }
        }
        let neck:Path
        if let turn {
            // Bend the whole neck. Its base stays on the breast even when
            // the beak swings back over a wing to point toward the tail.
            g = context
            g.translateBy(x:80,y:90)
            g.rotate(by:.degrees(turn))
            g.translateBy(x:-80,y:-90)
            let radians = turn * .pi / 180
            let bend = sin(radians)
            let x = 80 + 16*bend
            let y = 90 + 16*cos(radians)
            let arc = 16 + 15*bend - 13*cos(radians)
            neck = form([x-12,y, x-12,y-12,x+12,y-12,x+12,y,
                         x+12,108,89+arc,117,89,139,
                         88,150,71,150,70,139,
                         71+arc,117,x-12,110,x-12,y])
        } else {
            neck = form([78,68, 90,62,100,75,98,93, 96,112,105,128,92,140, 86,145,76,133,78,119, 79,100,65,81,78,68])
        }
        g.drawLayer { layer in
            layer.addFilter(.blur(radius:3))
            layer.translateBy(x:-3,y:3)
            layer.fill(neck,with:.color(.black.opacity(0.24)))
        }
        if turn != nil {
            paint(neck,[cream,.white,cream,.white],p(62,80),p(102,141))
            g.translateBy(x:-9,y:9)
        } else {
            paint(neck,[shade,cream,.white,cream],p(74,107),p(99,103))
        }
        let head = form([77,126, 75,112,96,110,100,124, 102,139,93,144,89,146, 82,143,78,137,77,126])
        paint(head,[.white,cream,Color(red:0.86,green:0.77,blue:0.61)],p(90,114),p(87,144))
        paint(form([82,138, 86,140,93,139,96,136, 95,148,95,155,89,156, 83,156,82,149,82,138]),[coral,.orange,coral],p(82,145),p(96,146))
        g.fill(form([78,128, 83,133,85,138,89,138, 92,137,96,133,99,128, 97,135,94,144,89,145, 85,145,81,136,78,128]),with:.color(.black.opacity(0.93)))
        g.fill(Path(ellipseIn:CGRect(x:86,y:153,width:6,height:3)),with:.color(ink))
    }
}

struct LakeHeader<Content:View>:View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder let content:Content
    var body: some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:9) { content }
                .frame(maxWidth:.infinity,alignment:.leading).layoutPriority(1)
            if !size.isAccessibilitySize {
                LakeSwan().frame(width:size >= .xxLarge ? 96 : 146)
                    .frame(height:166).padding(.trailing,10)
            }
        }.padding(.leading,7).frame(minHeight:168)
    }
}

struct Waterline:Shape {
    func path(in r:CGRect)->Path {
        var line = Path()
        line.move(to:CGPoint(x:0,y:r.midY))
        line.addCurve(to:CGPoint(x:r.maxX,y:r.midY),control1:CGPoint(x:r.width*0.4,y:-r.height),control2:CGPoint(x:r.width*0.62,y:2*r.height))
        return line
    }
}

extension View {
    func shore()->some View {
        padding(.vertical,10)
            .overlay(alignment:.top) { Divider() }
    }
}
