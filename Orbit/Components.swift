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
                    .background(accent.opacity(0.13),in:.rect(cornerRadius:8))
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
        padding(18).frame(maxWidth:.infinity,alignment:.leading)
            .glassPanel(accent)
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

extension View {
    func glassPanel(_ accent:Color) -> some View {
        modifier(OrbitGlass(shape:RoundedRectangle(cornerRadius:28,style:.continuous),accent:accent))
    }
}

struct GlassSelector<Option:Hashable>: View {
    let items:[Option]
    @Binding var selection:Option
    let accent:Color
    let title:(Option)->String
    @Namespace private var lens
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body:some View {
        HStack(spacing:0) {
            ForEach(items,id:\.self) { item in
                let selected = item == selection
                Button { selection = item } label: {
                    Text(title(item))
                        .font(.subheadline.weight(selected ? .semibold : .medium))
                        .foregroundStyle(.primary.opacity(selected ? 1 : 0.84))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .padding(.horizontal,5)
                        .frame(maxWidth:.infinity,minHeight:44)
                        .contentShape(Rectangle())
                        .background {
                            if selected {
                                Capsule().fill(LinearGradient(colors:[accent.opacity(0.46),accent.opacity(0.17),.white.opacity(0.14)],
                                    startPoint:.topLeading,endPoint:.bottomTrailing))
                                    .background { if solid { Capsule().fill(OrbitPalette.surface) } }
                                    .overlay(Capsule().strokeBorder(.white.opacity(0.46),lineWidth:0.9))
                                    .matchedGeometryEffect(id:"active",in:lens)
                            }
                        }
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(5)
            .modifier(OrbitGlass(shape:Capsule(),accent:accent,interactive:true))
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .animation(still ? nil : .spring(duration:0.38,bounce:0.14),value:selection)
            .sensoryFeedback(.selection,trigger:selection)
    }
}
