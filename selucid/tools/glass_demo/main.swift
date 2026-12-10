// Liquid Glass 시연: macOS 26 SDK에 있는 공개 API를 하나씩 보여 준다 (Soras 본체와는 별개의 시험용 앱).
// build: ./build.sh  ->  "Glass Demo.app"
import SwiftUI
import AppKit

@main
struct GlassDemoApp: App {
    var body: some Scene {
        WindowGroup("Liquid Glass 시연") { DemoView().frame(minWidth: 1040, minHeight: 760) }
            .windowStyle(.hiddenTitleBar)
    }
}

// MARK: - 뒤에 깔리는 그림 (유리는 뒤에 뭔가 있어야 보인다)

struct Backdrop: View {
    var kind: Int
    var moving: Bool
    var body: some View {
        TimelineView(.animation(paused: !moving)) { t in
            let s = t.date.timeIntervalSinceReferenceDate
            Canvas { c, size in
                switch kind {
                case 0:   // 색 띠와 글자
                    let cols: [Color] = [.red, .green, .yellow, .blue, .purple, .cyan, .orange, .pink]
                    let w = size.width / CGFloat(cols.count)
                    let shift = CGFloat(s.truncatingRemainder(dividingBy: 8)) / 8 * size.width
                    for i in 0..<cols.count * 2 {
                        let x = CGFloat(i) * w - shift
                        c.fill(Path(CGRect(x: x, y: 0, width: w + 1, height: size.height)), with: .color(cols[i % cols.count]))
                    }
                    for row in 0..<14 {
                        c.draw(Text("Soras  Liquid Glass  0123456789  가나다라마바사").font(.system(size: 20, weight: .bold)).foregroundStyle(.black.opacity(0.75)),
                               at: CGPoint(x: size.width / 2 + CGFloat(sin(s / 2 + Double(row))) * 60, y: CGFloat(row) * 62 + 30))
                    }
                case 1:   // 사진 같은 부드러운 색
                    c.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                        Gradient(colors: [Color(red: 0.1, green: 0.12, blue: 0.35), Color(red: 0.85, green: 0.35, blue: 0.45), Color(red: 1, green: 0.75, blue: 0.4)]),
                        startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                    for i in 0..<9 {
                        let a = s / 3 + Double(i) * 0.7
                        let p = CGPoint(x: size.width * (0.5 + 0.42 * cos(a * (1 + Double(i) * 0.07))), y: size.height * (0.5 + 0.4 * sin(a * 1.3)))
                        c.fill(Path(ellipseIn: CGRect(x: p.x - 70, y: p.y - 70, width: 140, height: 140)),
                               with: .color([Color.white, .yellow, .cyan, .mint][i % 4].opacity(0.55)))
                    }
                case 2:   // 어두운 바탕
                    c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.08)))
                    for i in 0..<40 {
                        let x = CGFloat((i * 97) % 1000) / 1000 * size.width, y = CGFloat((i * 61) % 1000) / 1000 * size.height
                        c.fill(Path(CGRect(x: x, y: y, width: 90, height: 6)), with: .color(.white.opacity(0.5)))
                    }
                default:  // 밝은 바탕
                    c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.95)))
                    for i in 0..<40 {
                        let x = CGFloat((i * 97) % 1000) / 1000 * size.width, y = CGFloat((i * 61) % 1000) / 1000 * size.height
                        c.fill(Path(CGRect(x: x, y: y, width: 90, height: 6)), with: .color(.black.opacity(0.6)))
                    }
                }
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - 창

enum Page: String, CaseIterable, Identifiable {
    case kinds = "1. 유리 종류"
    case tint = "2. 색 입히기"
    case interactive = "3. 누르면 반응"
    case shapes = "4. 모양"
    case merge = "5. 가까우면 붙기"
    case morph = "6. 모양 바꾸기"
    case union = "7. 하나로 묶기"
    case buttons = "8. 유리 버튼"
    case appkit = "9. AppKit 유리"
    case bulge = "10. 가장자리 물방울"
    var id: String { rawValue }
}

struct DemoView: View {
    @State private var page = Page.kinds
    @State private var backdrop = 0
    @State private var moving = true
    var body: some View {
        ZStack {
            Backdrop(kind: backdrop, moving: moving)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Page.allCases) { p in
                        Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { page = p } } label: {
                            Text(p.rawValue).font(.system(size: 13, weight: page == p ? .bold : .regular))
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).frame(height: 30)
                                .background(RoundedRectangle(cornerRadius: 9).fill(page == p ? Color.accentColor : .clear))
                                .foregroundStyle(page == p ? .white : .primary)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    Divider().padding(.vertical, 6)
                    Text("뒤 그림").font(.caption).foregroundStyle(.secondary)
                    Picker("", selection: $backdrop) {
                        Text("색 띠").tag(0); Text("사진").tag(1); Text("어둠").tag(2); Text("밝음").tag(3)
                    }.pickerStyle(.segmented).labelsHidden()
                    Toggle("움직이기", isOn: $moving).toggleStyle(.switch).controlSize(.small)
                }
                .padding(12).frame(width: 220)
                .glassEffect(.regular, in: .rect(cornerRadius: 22))

                VStack(alignment: .leading, spacing: 0) {
                    switch page {
                    case .kinds: KindsPage()
                    case .tint: TintPage()
                    case .interactive: InteractivePage()
                    case .shapes: ShapesPage()
                    case .merge: MergePage()
                    case .morph: MorphPage()
                    case .union: UnionPage()
                    case .buttons: ButtonsPage()
                    case .appkit: AppKitPage()
                    case .bulge: BulgePage()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, 18).padding(.top, 40).padding(.bottom, 18)
        }
    }
}

/// 쪽마다 맨 위에 붙는 설명: 무엇인지와 코드
struct Note: View {
    var title: String
    var code: String
    var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 17, weight: .bold))
            Text(code).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            Text(text).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.72)))
        .foregroundStyle(.white)
        .padding(.bottom, 18)
    }
}

struct Tag: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 11, design: .monospaced)).padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(.black.opacity(0.72))).foregroundStyle(.white)
    }
}

// MARK: 1

struct KindsPage: View {
    var body: some View {
        Note(title: "유리 종류 3가지", code: ".glassEffect(.regular)   .glassEffect(.clear)   .glassEffect(.identity)",
             text: "regular: 뒤를 흐리게 하고 글자가 읽히게 밝기를 맞춥니다. clear: 훨씬 투명해서 뒤가 그대로 비칩니다. identity: 유리 없음(켜고 끌 때 씁니다). 공개된 종류는 이 셋뿐입니다.")
        HStack(spacing: 22) {
            sample("regular", .regular)
            sample("clear", .clear)
            sample("identity", .identity)
        }
    }
    func sample(_ name: String, _ g: Glass) -> some View {
        VStack(spacing: 8) {
            VStack(spacing: 6) {
                Image(systemName: "drop.fill").font(.system(size: 30))
                Text("유리 위 글자").font(.system(size: 15, weight: .semibold))
            }
            .frame(width: 210, height: 210)
            .glassEffect(g, in: .rect(cornerRadius: 40))
            Tag(".\(name)")
        }
    }
}

// MARK: 2

struct TintPage: View {
    @State private var hue = 0.58
    @State private var strength = 0.5
    var body: some View {
        Note(title: "색 입히기", code: ".glassEffect(.regular.tint(색))   .glassEffect(.clear.tint(색))",
             text: "유리에 색을 섞습니다. 색의 불투명도로 진하기를 조절합니다. Soras의 화면 전환에서 그림 색을 유리에 물들일 때 쓰는 방법입니다.")
        let c = Color(hue: hue, saturation: 0.9, brightness: 1).opacity(strength)
        HStack(spacing: 22) {
            VStack(spacing: 8) { Text("regular + tint").font(.headline).frame(width: 210, height: 160).glassEffect(.regular.tint(c), in: .rect(cornerRadius: 36)); Tag(".regular.tint") }
            VStack(spacing: 8) { Text("clear + tint").font(.headline).frame(width: 210, height: 160).glassEffect(.clear.tint(c), in: .rect(cornerRadius: 36)); Tag(".clear.tint") }
        }
        VStack(alignment: .leading) {
            HStack { Text("색").frame(width: 50, alignment: .leading); Slider(value: $hue, in: 0...1) }
            HStack { Text("진하기").frame(width: 50, alignment: .leading); Slider(value: $strength, in: 0...1) }
        }
        .padding(14).frame(width: 440).glassEffect(.regular, in: .rect(cornerRadius: 18)).padding(.top, 18)
    }
}

// MARK: 3

struct InteractivePage: View {
    var body: some View {
        Note(title: "누르면 반응하는 유리", code: ".glassEffect(.regular.interactive())",
             text: "누르고 있으면 유리가 커지면서 빛이 누른 자리를 따라 번지고, 놓으면 탱글하고 돌아옵니다. 시스템이 알아서 해 주는 움직임이라 세기나 속도는 고를 수 없습니다. 아래 둘을 눌러서 끌어 보세요.")
        HStack(spacing: 30) {
            VStack(spacing: 8) {
                Text("interactive").font(.headline).frame(width: 220, height: 90)
                    .glassEffect(.regular.interactive(), in: .capsule)
                Tag(".regular.interactive()")
            }
            VStack(spacing: 8) {
                Text("그냥 유리").font(.headline).frame(width: 220, height: 90)
                    .glassEffect(.regular, in: .capsule)
                Tag(".regular")
            }
            VStack(spacing: 8) {
                Image(systemName: "hand.tap.fill").font(.system(size: 26)).frame(width: 90, height: 90)
                    .glassEffect(.clear.interactive(), in: .circle)
                Tag(".clear.interactive()")
            }
        }
    }
}

// MARK: 4

struct Blob: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.midY), control1: CGPoint(x: r.maxX, y: r.minY), control2: CGPoint(x: r.maxX * 0.8, y: r.midY * 0.6))
        p.addCurve(to: CGPoint(x: r.midX, y: r.maxY), control1: CGPoint(x: r.maxX * 1.1, y: r.maxY), control2: CGPoint(x: r.maxX * 0.7, y: r.maxY))
        p.addCurve(to: CGPoint(x: r.minX, y: r.midY), control1: CGPoint(x: r.minX, y: r.maxY), control2: CGPoint(x: r.minX, y: r.maxY * 0.8))
        p.addCurve(to: CGPoint(x: r.midX, y: r.minY), control1: CGPoint(x: r.minX, y: r.minY * 1.2), control2: CGPoint(x: r.midX * 0.5, y: r.minY))
        return p
    }
}

struct ShapesPage: View {
    @State private var radius: CGFloat = 30
    var body: some View {
        Note(title: "모양", code: ".glassEffect(.regular, in: .capsule / .circle / .rect(cornerRadius:) / 내가 만든 Shape)",
             text: "유리는 어떤 Shape로든 자를 수 있습니다. 직접 그린 모양도 됩니다(가장자리 굴절도 그 모양을 따라갑니다).")
        HStack(spacing: 22) {
            VStack(spacing: 8) { Color.clear.frame(width: 180, height: 80).glassEffect(.regular, in: .capsule); Tag(".capsule") }
            VStack(spacing: 8) { Color.clear.frame(width: 110, height: 110).glassEffect(.regular, in: .circle); Tag(".circle") }
            VStack(spacing: 8) { Color.clear.frame(width: 160, height: 110).glassEffect(.regular, in: .rect(cornerRadius: radius)); Tag(".rect(cornerRadius: \(Int(radius)))") }
            VStack(spacing: 8) { Color.clear.frame(width: 140, height: 120).glassEffect(.regular, in: Blob()); Tag("직접 그린 Shape") }
        }
        HStack { Text("모서리"); Slider(value: $radius, in: 0...55) }
            .padding(14).frame(width: 360).glassEffect(.regular, in: .rect(cornerRadius: 18)).padding(.top, 18)
    }
}

// MARK: 5

struct MergePage: View {
    @State private var spacing: CGFloat = 40
    @State private var drag = CGSize(width: 190, height: 0)
    @State private var start = CGSize(width: 190, height: 0)
    var body: some View {
        Note(title: "가까우면 물방울처럼 붙기", code: "GlassEffectContainer(spacing: 거리) { 유리 여러 개 }",
             text: "같은 컨테이너 안의 유리들은 서로 '거리' 안으로 들어오면 물방울처럼 늘어나 붙고, 멀어지면 떨어집니다. 오른쪽 동그라미를 끌어서 왼쪽에 가까이 대 보세요. 밖으로 밀어 나가는 '뽀잉'을 만들 때 가장 쓸모 있는 기능입니다.")
        GlassEffectContainer(spacing: spacing) {
            ZStack {
                Image(systemName: "circle.grid.cross").font(.system(size: 26)).frame(width: 130, height: 130)
                    .glassEffect(.regular, in: .circle)
                Image(systemName: "hand.draw.fill").font(.system(size: 22)).frame(width: 90, height: 90)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .offset(drag)
                    .gesture(DragGesture().onChanged { v in drag = CGSize(width: start.width + v.translation.width, height: start.height + v.translation.height) }
                        .onEnded { _ in start = drag })
            }
            .frame(width: 640, height: 300)
        }
        HStack { Text("붙는 거리 \(Int(spacing))"); Slider(value: $spacing, in: 0...120) }
            .padding(14).frame(width: 400).glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}

// MARK: 6

struct MorphPage: View {
    @Namespace private var ns
    @State private var open = false
    @State private var kind = 0
    var body: some View {
        Note(title: "모양 바꾸기 (하나가 여럿으로)", code: ".glassEffectID(이름, in: namespace)   .glassEffectTransition(.matchedGeometry / .materialize / .identity)",
             text: "같은 컨테이너 안에서 유리가 생기거나 사라질 때, 옆의 유리에서 갈라져 나오거나(matchedGeometry) 제자리에서 맺히듯 나타납니다(materialize). 버튼을 눌러 보세요. Soras의 알약이 제어 센터로 펼쳐지는 방식입니다.")
        let tr: GlassEffectTransition = kind == 0 ? .matchedGeometry : kind == 1 ? .materialize : .identity
        GlassEffectContainer(spacing: 20) {
            HStack(spacing: 14) {
                Button { withAnimation(.spring(response: 0.5, dampingFraction: 0.7)) { open.toggle() } } label: {
                    Image(systemName: open ? "xmark" : "plus").font(.system(size: 22, weight: .semibold)).frame(width: 70, height: 70).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle).glassEffectID("main", in: ns)
                if open {
                    ForEach(["pencil", "trash", "square.and.arrow.up", "heart"], id: \.self) { s in
                        Image(systemName: s).font(.system(size: 20)).frame(width: 70, height: 70)
                            .glassEffect(.regular, in: .circle).glassEffectID(s, in: ns).glassEffectTransition(tr)
                    }
                }
            }
            .frame(width: 640, height: 160, alignment: .leading)
        }
        Picker("", selection: $kind) { Text("matchedGeometry").tag(0); Text("materialize").tag(1); Text("identity").tag(2) }
            .pickerStyle(.segmented).labelsHidden().frame(width: 420)
            .padding(12).glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}

// MARK: 7

struct UnionPage: View {
    @Namespace private var ns
    @State private var joined = true
    var body: some View {
        Note(title: "하나로 묶기", code: ".glassEffectUnion(id: 이름, namespace: namespace)",
             text: "떨어져 있는 유리 여러 개를 한 덩어리의 유리로 그립니다. 같은 이름을 준 것끼리 묶입니다.")
        GlassEffectContainer(spacing: 0) {
            HStack(spacing: 18) {
                ForEach(0..<4) { i in
                    Image(systemName: ["sun.max.fill", "moon.fill", "cloud.fill", "bolt.fill"][i]).font(.system(size: 22)).frame(width: 74, height: 74)
                        .glassEffect(.regular, in: .rect(cornerRadius: 22))
                        .glassEffectUnion(id: joined ? (i < 2 ? "a" : "b") : "\(i)", namespace: ns)
                }
            }
        }
        .frame(height: 130)
        Toggle("둘씩 묶기", isOn: $joined.animation(.spring(response: 0.45, dampingFraction: 0.75))).toggleStyle(.switch)
            .padding(14).glassEffect(.regular, in: .rect(cornerRadius: 18))
    }
}

// MARK: 8

struct ButtonsPage: View {
    var body: some View {
        Note(title: "유리 버튼", code: ".buttonStyle(.glass)   .buttonStyle(.glassProminent)   .buttonStyle(.glass(.clear))",
             text: "시스템이 주는 유리 버튼입니다. 누르면 interactive 유리처럼 반응합니다. glassProminent는 강조 색이 들어갑니다. .tint로 색을 바꿉니다.")
        HStack(spacing: 18) {
            VStack(spacing: 8) { Button("glass") {}.buttonStyle(.glass).controlSize(.extraLarge); Tag(".glass") }
            VStack(spacing: 8) { Button("glassProminent") {}.buttonStyle(.glassProminent).controlSize(.extraLarge); Tag(".glassProminent") }
            VStack(spacing: 8) { Button("glass(.clear)") {}.buttonStyle(.glass(.clear)).controlSize(.extraLarge); Tag(".glass(.clear)") }
            VStack(spacing: 8) { Button("tint") {}.buttonStyle(.glassProminent).tint(.pink).controlSize(.extraLarge); Tag(".glassProminent + .tint(.pink)") }
            VStack(spacing: 8) { Button { } label: { Image(systemName: "gearshape.fill") }.buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.extraLarge); Tag(".glass + 원") }
        }
    }
}

// MARK: 9

struct AppKitGlass: NSViewRepresentable {
    var clear: Bool
    var radius: CGFloat
    var tint: NSColor?
    func makeNSView(context: Context) -> NSGlassEffectView {
        let v = NSGlassEffectView()
        let label = NSTextField(labelWithString: "NSGlassEffectView")
        label.font = .boldSystemFont(ofSize: 14); label.alignment = .center
        v.contentView = label
        return v
    }
    func updateNSView(_ v: NSGlassEffectView, context: Context) {
        v.style = clear ? .clear : .regular
        v.cornerRadius = radius
        v.tintColor = tint
    }
}

struct AppKitPage: View {
    @State private var radius: CGFloat = 30
    @State private var tinted = false
    var body: some View {
        Note(title: "AppKit 유리 (창·뷰에 직접)", code: "NSGlassEffectView  (style: .regular / .clear, cornerRadius, tintColor)   NSGlassEffectContainerView(spacing)",
             text: "SwiftUI가 아닌 곳에서 쓰는 같은 유리입니다. 고를 수 있는 것은 종류, 모서리, 색 세 가지뿐입니다. Soras의 화면 전환 유리와 가장자리 물방울 창이 이것으로 만들어져 있습니다.")
        let tint: NSColor? = tinted ? NSColor.systemTeal.withAlphaComponent(0.45) : nil
        HStack(spacing: 22) {
            VStack(spacing: 8) { AppKitGlass(clear: false, radius: radius, tint: tint).frame(width: 230, height: 150); Tag("style = .regular") }
            VStack(spacing: 8) { AppKitGlass(clear: true, radius: radius, tint: tint).frame(width: 230, height: 150); Tag("style = .clear") }
        }
        HStack(spacing: 14) { Text("모서리"); Slider(value: $radius, in: 0...75).frame(width: 200); Toggle("색", isOn: $tinted).toggleStyle(.switch) }
            .padding(14).glassEffect(.regular, in: .rect(cornerRadius: 18)).padding(.top, 18)
    }
}

// MARK: 10: 밀어서 나가기에 쓸 만한 조합

struct BulgePage: View {
    @State private var push: CGFloat = 0
    @State private var style = 0
    var body: some View {
        Note(title: "가장자리 물방울 (밀어서 나가기 후보)", code: "GlassEffectContainer + 벽에 붙은 얇은 유리 + 따라오는 방울",
             text: "아래 네모 안에서 오른쪽으로 끌면 '밀기'가 쌓입니다. 방울이 벽에서 부풀어 오르다가, 끝까지 밀고 놓으면 튕깁니다. 위의 API만으로 만들 수 있는 세 가지 방식을 비교해 보세요.")
        ZStack(alignment: .trailing) {
            RoundedRectangle(cornerRadius: 18).fill(.black.opacity(0.35))
            Text("여기를 오른쪽으로 끌기 →").foregroundStyle(.white).font(.headline)
            GlassEffectContainer(spacing: style == 0 ? 50 : 0) {
                ZStack(alignment: .trailing) {
                    if style == 0 {
                        // 벽(얇은 유리 띠)과 방울이 붙었다 떨어진다
                        Color.clear.frame(width: 10, height: 300).glassEffect(.regular, in: .capsule)
                        Color.clear.frame(width: 70, height: 70).glassEffect(.regular, in: .circle)
                            .offset(x: 60 - push * 110).opacity(push > 0.01 ? 1 : 0)
                    } else if style == 1 {
                        // 하나의 유리가 벽에서 부풀어 오른다
                        Color.clear.frame(width: 12 + push * 60, height: 120 + push * 110)
                            .glassEffect(.regular, in: .capsule).offset(x: 6)
                            .opacity(push > 0.01 ? 1 : 0)
                    } else {
                        // 색이 들어간 투명 유리
                        Color.clear.frame(width: 12 + push * 60, height: 120 + push * 110)
                            .glassEffect(.clear.tint(Color.accentColor.opacity(0.25 + Double(push) * 0.4)), in: .capsule).offset(x: 6)
                            .opacity(push > 0.01 ? 1 : 0)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }
        }
        .frame(width: 640, height: 320)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in push = min(max(v.translation.width / 260, 0), 1) }
            .onEnded { _ in
                if push > 0.95 {
                    withAnimation(.easeOut(duration: 0.08)) { push = 1.5 }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { withAnimation(.spring(response: 0.42, dampingFraction: 0.34)) { push = 0 } }
                } else {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.5)) { push = 0 }
                }
            })
        Picker("", selection: $style) { Text("방울이 벽에 붙기").tag(0); Text("벽에서 부풀기").tag(1); Text("색 있는 투명 유리").tag(2) }
            .pickerStyle(.segmented).labelsHidden().frame(width: 460)
            .padding(12).glassEffect(.regular, in: .rect(cornerRadius: 18)).padding(.top, 14)
    }
}
