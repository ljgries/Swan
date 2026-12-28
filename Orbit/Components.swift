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
                                Waterline().stroke(accent,style:StrokeStyle(lineWidth:2,lineCap:.round))
                                    .frame(width:38,height:7).offset(y:19)
                                    .matchedGeometryEffect(id:"active",in:lens)
                            }
                        }
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(.bottom,4)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .animation(still ? nil : .spring(duration:0.38,bounce:0.14),value:selection)
            .sensoryFeedback(.selection,trigger:selection)
    }
}

// An overhead drawing, in a 160 by 180 coordinate space. The wake expands
// independently so the silhouette stays sharp at any display scale.
struct LakeSwan: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase
    var body:some View {
        TimelineView(.animation(minimumInterval:1/18,paused:still || phase != .active)) { tick in
            Canvas { g,size in
                let t = still ? 0 : tick.date.timeIntervalSinceReferenceDate
                let k = min(size.width/160,size.height/180)
                g.translateBy(x:size.width/2,y:size.height/2)
                g.scaleBy(x:k,y:k)
                g.translateBy(x:-80,y:-90)
                for i in 0..<5 {
                    let u = (t/12+Double(i)/5).truncatingRemainder(dividingBy:1)
                    let r = 6 + 70*u
                    var wave = g; wave.opacity = 0.8*sin(u * .pi); let oval = Path(ellipseIn:CGRect(x:64-r,y:144-r*0.54,width:2*r,height:1.08*r))
                    wave.stroke(oval,with:.linearGradient(Gradient(colors:[sky.opacity(0.06),.white.opacity(0.39),.clear,aqua.opacity(0.44)]),startPoint:CGPoint(x:5,y:123),endPoint:CGPoint(x:135,y:174)),lineWidth:0.85)
                }
                for i in 0..<4 {
                    var wake = g
                    let u = (t/16+Double(i)/4).truncatingRemainder(dividingBy:1)
                    wake.opacity = 0.42*sin(u * .pi)
                    wake.translateBy(x:83,y:95)
                    wake.rotate(by:.degrees(25))
                    let r = 44+u*44
                    let path = Path(ellipseIn:CGRect(x:-r,y:-1.31*r,width:2*r,height:2.62*r))
                    wake.stroke(path,with:.linearGradient(Gradient(colors:[.clear,sky.opacity(0.68),.clear,.white.opacity(0.4),.clear]),startPoint:CGPoint(x:0,y:-r),endPoint:CGPoint(x:0,y:r)),lineWidth:1.15)
                }
                g.translateBy(x:2*sin(t*0.48),y:2.6*cos(t*0.56))
                g.translateBy(x:80,y:90)
                g.rotate(by:.degrees(25+1.8*sin(t*0.35)))
                g.translateBy(x:-80,y:-90)
                Self.draw(&g)
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }

    static func draw(_ context:inout GraphicsContext) {
        let g = context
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
        let neck = form([78,68, 90,62,100,75,98,93, 96,112,105,128,92,140, 86,145,76,133,78,119, 79,100,65,81,78,68])
        g.drawLayer { layer in
            layer.addFilter(.blur(radius:3))
            layer.translateBy(x:-3,y:3)
            layer.fill(neck,with:.color(.black.opacity(0.24)))
        }
        paint(neck,[shade,cream,.white,cream],p(74,107),p(99,103))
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
                LakeSwan().frame(width:148,height:166).scaleEffect(1.06)
                    .frame(minWidth:68,idealWidth:134,maxWidth:148)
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

private struct Shore: InsettableShape {
    var insetAmount: CGFloat = 0
    func inset(by amount:CGFloat) -> Shore { Shore(insetAmount:insetAmount+amount) }
    func path(in rect:CGRect)->Path {
        let r = rect.insetBy(dx:insetAmount,dy:insetAmount)
        let w = r.width, h = r.height
        var p = Path()
        p.move(to:CGPoint(x:0,y:16))
        p.addCurve(to:CGPoint(x:w,y:12),control1:CGPoint(x:0.44*w,y:-19),control2:CGPoint(x:0.63*w,y:47))
        p.addLine(to:CGPoint(x:w,y:h-15))
        p.addCurve(to:CGPoint(x:0,y:h-12),control1:CGPoint(x:0.67*w,y:h+21),control2:CGPoint(x:0.26*w,y:h-39))
        p.closeSubpath()
        return p.offsetBy(dx:r.minX,dy:r.minY)
    }
}

extension View {
    func shore(_ accent:Color)->some View {
        padding(.horizontal,26).padding(.vertical,20)
            .modifier(OrbitGlass(shape:Shore(),accent:accent))
            .padding(.horizontal,-44)
    }
}
