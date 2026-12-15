// Murr — стиль «Liquid Glass»: цвета, стеклянные карточки, кнопки-пилюли, фон с цветными пятнами.
import SwiftUI
import AppKit

extension Color {
    /// Цвет, который сам меняется в тёмной и светлой теме.
    static func dyn(_ dark: UInt32, _ da: Double = 1, _ light: UInt32, _ la: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { ap in
            let isDark = ap.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let v = isDark ? dark : light, a = isDark ? da : la
            return NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                           blue: CGFloat(v & 0xff) / 255, alpha: CGFloat(a))
        })
    }
    static func hex(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255, opacity: a)
    }
}

enum T {
    static let bg = Color.dyn(0x0a0d2a, 1, 0xeceef5, 1)
    static let tx = Color.dyn(0xf4f6ff, 1, 0x151a2a, 1)
    static let mut = Color.dyn(0xe8eeff, 0.62, 0x69728a, 1)
    static let ac = Color.dyn(0x4d9bff, 1, 0x2f7bff, 1)
    static let ac2 = Color.dyn(0x7af5d6, 1, 0x0fb8a0, 1)
    static let red = Color.dyn(0xff6b81, 1, 0xe5384f, 1)
    static let amb = Color.dyn(0xffc46b, 1, 0xc98200, 1)
    static let green = Color.dyn(0x3fe3a8, 1, 0x0a9a6a, 1)
    static let g1 = Color.dyn(0xffffff, 0.17, 0xffffff, 0.8)
    static let g2 = Color.dyn(0xffffff, 0.05, 0xffffff, 0.42)
    static let gb = Color.dyn(0xffffff, 0.24, 0xffffff, 0.95)
    static let hi = Color.dyn(0xffffff, 0.6, 0xffffff, 1)
    static let lo = Color.dyn(0xffffff, 0.12, 0x7882a0, 0.18)
    static let sh = Color.dyn(0x02041e, 0.45, 0x5a648c, 0.22)
    static let row = Color.dyn(0xffffff, 0.07, 0xffffff, 0.55)
    static let b1 = Color.dyn(0x6d3cff, 1, 0xb9a6ff, 1)
    static let b2 = Color.dyn(0x2a7bff, 1, 0x9cc4ff, 1)
    static let b3 = Color.dyn(0x12cdb8, 1, 0xa6f0e2, 1)
    static let b4 = Color.dyn(0xff4fa3, 1, 0xffc0dc, 1)
    static let spring = Animation.spring(response: 0.45, dampingFraction: 0.62)
}

// MARK: - Фон

struct Blobs: View {
    @State private var go = false
    @Environment(\.colorScheme) var cs
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                T.bg
                blob(T.b1, 520).position(x: 140, y: 140).offset(x: go ? 60 : 0, y: go ? -40 : 0)
                blob(T.b2, 560).position(x: w - 120, y: h * 0.1 + 280).offset(x: go ? -50 : 10, y: go ? 40 : 0)
                blob(T.b3, 480).position(x: w * 0.3 + 240, y: h + 20).offset(x: go ? 50 : -20, y: go ? -50 : 0)
                blob(T.b4, 360).position(x: w * 0.88 - 180, y: h - 60).offset(x: go ? -40 : 30, y: go ? -30 : 10)
            }
        }
        .ignoresSafeArea()
        // Пятна плавают только пока Murr на переднем плане: так окно почти не тратит процессор в фоне.
        .onAppear { if NSApp.isActive { start() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in start() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            withTransaction(Transaction(animation: nil)) { go = false }
        }
    }
    func start() {
        withTransaction(Transaction(animation: nil)) { go = false }
        withAnimation(.easeInOut(duration: 11).repeatForever(autoreverses: true)) { go = true }
    }
    /// Мягкое пятно: радиальный градиент вместо размытия (blur на каждом кадре очень дорогой).
    func blob(_ c: Color, _ size: CGFloat) -> some View {
        Circle()
            .fill(RadialGradient(colors: [c, c.opacity(0.6), c.opacity(0.22), c.opacity(0)], center: .center, startRadius: 0, endRadius: size * 0.78))
            .frame(width: size * 1.56, height: size * 1.56)
            .opacity(cs == .dark ? 0.55 : 0.8)
    }
}

// MARK: - Стекло

struct GlassBG: ViewModifier {
    var radius: CGFloat = 24
    var shadow = true
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(LinearGradient(colors: [T.g1, T.g2], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            )
            .overlay(shape.strokeBorder(LinearGradient(colors: [T.hi, T.gb, T.lo], startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .clipShape(shape)
            .shadow(color: shadow ? T.sh : .clear, radius: 18, y: 12)
    }
}

extension View {
    func glass(_ radius: CGFloat = 24, shadow: Bool = true) -> some View { modifier(GlassBG(radius: radius, shadow: shadow)) }
    func card() -> some View { self.padding(20).frame(maxWidth: .infinity, alignment: .leading).glass() }
}

// MARK: - Кнопки

enum PillKind { case plain, blue, red }
enum PillSize { case sm, md, big }

struct PillStyle: ButtonStyle {
    var kind: PillKind = .plain
    var size: PillSize = .md
    func makeBody(configuration: Configuration) -> some View { PillBody(cfg: configuration, kind: kind, size: size) }

    struct PillBody: View {
        let cfg: ButtonStyleConfiguration
        let kind: PillKind
        let size: PillSize
        @State private var hover = false
        @Environment(\.isEnabled) var enabled
        var body: some View {
            let pad: (CGFloat, CGFloat) = size == .sm ? (14, 6) : size == .md ? (20, 10) : (26, 14)
            cfg.label
                .font(.system(size: size == .sm ? 12.5 : size == .md ? 14 : 16, weight: size == .sm ? .medium : .semibold))
                .foregroundStyle(kind == .plain ? T.tx : Color.white)
                .padding(.horizontal, pad.0).padding(.vertical, pad.1)
                .background(bg)
                .overlay(Capsule().strokeBorder(kind == .plain ? T.gb : Color.white.opacity(0.5), lineWidth: 1))
                .overlay(Capsule().strokeBorder(LinearGradient(colors: [Color.white.opacity(kind == .plain ? 0.5 : 0.7), .clear], startPoint: .top, endPoint: .center), lineWidth: 1.5).blendMode(.overlay))
                .clipShape(Capsule())
                .shadow(color: glow, radius: 12, y: 8)
                .scaleEffect(cfg.isPressed ? 0.96 : hover && enabled ? 1.05 : 1)
                .opacity(enabled ? 1 : 0.4)
                .animation(T.spring, value: hover)
                .animation(T.spring, value: cfg.isPressed)
                .onHover { hover = $0 }
                .contentShape(Capsule())
        }
        @ViewBuilder var bg: some View {
            switch kind {
            case .plain:
                ZStack { Capsule().fill(.ultraThinMaterial); Capsule().fill(LinearGradient(colors: [T.g1, T.g2], startPoint: .topLeading, endPoint: .bottomTrailing)) }
            case .blue:
                Capsule().fill(LinearGradient(colors: [.hex(0x5aa8ff), .hex(0x2f6bff)], startPoint: .top, endPoint: .bottom))
            case .red:
                Capsule().fill(LinearGradient(colors: [.hex(0xff8a9a), .hex(0xe23a57)], startPoint: .top, endPoint: .bottom))
            }
        }
        var glow: Color {
            switch kind { case .plain: return T.sh; case .blue: return .hex(0x2f6bff, 0.5); case .red: return .hex(0xe23a57, 0.45) }
        }
    }
}

extension View {
    func pill(_ kind: PillKind = .plain, _ size: PillSize = .md) -> some View { buttonStyle(PillStyle(kind: kind, size: size)) }
}

/// Большая кнопка со стрелкой в кружке справа.
struct BigButtonLabel: View {
    var text: String
    var arrow = "→"
    var body: some View {
        HStack(spacing: 12) {
            Text(text)
            Text(arrow).font(.system(size: 16, weight: .bold))
                .frame(width: 32, height: 32).background(Circle().fill(Color.white.opacity(0.28)))
        }
        .padding(.trailing, -14)
    }
}

// MARK: - Мелкие элементы

struct Bub: View {
    var symbol: String
    var colors: [Color]
    var size: CGFloat = 30
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size / 3, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(RoundedRectangle(cornerRadius: size / 3, style: .continuous)
                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.6), .clear], startPoint: .top, endPoint: .center), lineWidth: 1))
            .shadow(color: .black.opacity(0.2), radius: 5, y: 3)
    }
}

enum TagKind { case hi, lo, ad }

struct Tag: View {
    var text: String
    var kind: TagKind
    var body: some View {
        let c: Color = kind == .hi ? T.green : kind == .lo ? T.amb : T.red
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(c)
            .padding(.horizontal, 9).padding(.vertical, 2)
            .background(Capsule().fill(c.opacity(0.2)))
    }
}

/// Метка риска: красная «важно» или жёлтая «осторожно».
struct RiskTag: View {
    var risk: RiskNote
    var body: some View {
        if risk.level == .important { Tag(text: "важно, лучше не трогать", kind: .ad).help(risk.text) }
        else if risk.level == .careful { Tag(text: "осторожно", kind: .lo).help(risk.text) }
    }
}

struct RiskLine: View {
    var risk: RiskNote
    var body: some View {
        if risk.level != .none {
            Text(risk.text).font(.system(size: 12)).foregroundStyle(risk.level == .important ? T.red : T.amb)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct Bar: View {
    var frac: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(T.lo)
                Capsule().fill(LinearGradient(colors: [T.ac, T.ac2], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(2, g.size.width * min(1, max(0, frac))))
            }
        }
        .frame(height: 7)
    }
}

struct Spin: View {
    var text: String
    var body: some View {
        HStack(spacing: 12) { ProgressView().controlSize(.small); Text(text).foregroundStyle(T.mut) }
            .padding(.vertical, 16).padding(.horizontal, 6)
    }
}

struct Empty: View {
    var text: String
    var body: some View {
        Text(text).foregroundStyle(T.mut).frame(maxWidth: .infinity).padding(.vertical, 22).multilineTextAlignment(.center)
    }
}

struct Warn: View {
    var text: String
    var body: some View {
        Text(text).foregroundStyle(T.amb).padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.hex(0xffc46b, 0.14)))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.hex(0xffc46b, 0.4)))
    }
}

struct KV: View {
    var k: String
    var v: String?
    var body: some View {
        if let v {
            VStack(spacing: 0) {
                HStack { Text(k).foregroundStyle(T.mut); Spacer(); Text(v).fontWeight(.semibold).multilineTextAlignment(.trailing) }
                    .padding(.vertical, 7).padding(.horizontal, 2)
                Divider().overlay(T.lo)
            }
        }
    }
}

struct RowDivider: View { var body: some View { Rectangle().fill(T.lo).frame(height: 1) } }

/// Квадратная иконка: настоящая иконка приложения, если есть, иначе цветная буква.
struct Avatar: View {
    var name: String
    var path: String?
    var size: CGFloat = 40
    var body: some View {
        let h = Double(name.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 })
        ZStack {
            if let path, FileManager.default.fileExists(atPath: path) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hue: h / 360, saturation: 0.75, brightness: 0.9),
                                                  Color(hue: (h + 45).truncatingRemainder(dividingBy: 360) / 360, saturation: 0.8, brightness: 0.8)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased())
                    .font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
    }
}

struct Chevron: View {
    @Binding var open: Bool
    var body: some View {
        Button { withAnimation(T.spring) { open.toggle() } } label: {
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(T.mut)
                .rotationEffect(.degrees(open ? 90 : 0)).padding(6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

struct SectionHead: View {
    var title: String
    var note: String = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 16, weight: .bold))
            Spacer()
            Text(note).font(.system(size: 12)).foregroundStyle(T.mut).lineLimit(1).truncationMode(.middle)
        }.padding(.bottom, 6)
    }
}

struct PageTitle: View {
    var title: String
    var sub: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 30, weight: .bold))
            Text(sub).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true)
        }.padding(.bottom, 18).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Stat: View {
    var big: String
    var label: String
    var bigSize: CGFloat = 26
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(big).font(.system(size: bigSize, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).glass()
    }
}

/// Переключатель вкладок с «линзой», которая перетекает к выбранной вкладке.
struct Seg<V: Hashable>: View {
    var items: [(V, String)]
    @Binding var sel: V
    var small = false
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                let (v, t) = items[i]
                Button { withAnimation(.spring(response: 0.5, dampingFraction: 0.68)) { sel = v } } label: {
                    Text(t).font(.system(size: small ? 13 : 14, weight: .semibold))
                        .foregroundStyle(sel == v ? T.tx : T.mut)
                        .padding(.horizontal, small ? 16 : 22).padding(.vertical, small ? 6 : 9)
                        .background {
                            if sel == v {
                                Capsule().fill(LinearGradient(colors: [T.g1, T.g2], startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .overlay(Capsule().strokeBorder(T.gb))
                                    .shadow(color: T.sh, radius: 8, y: 4)
                                    .matchedGeometryEffect(id: "lens", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(5).glass(999, shadow: false)
        .padding(.bottom, small ? 14 : 18)
    }
}
