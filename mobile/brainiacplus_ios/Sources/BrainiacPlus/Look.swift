// NON VERIFICATO: compila solo con l'SDK iOS (vedi BrainiacPlusApp.swift).
#if canImport(UIKit)
import BrainiacLink
import SwiftUI
import UIKit

// L'aspetto di BrainiacPlus su iPhone e iPad: la notte con le stelle, il
// vetro, l'arancione di «avanti» e il viola di «sei qui». Gli stessi colori
// del computer (`lib/core/widgets/cosmic/`); navigazione, tastiera e gesti
// restano quelli di Apple.

/// I colori della notte.
enum Neon {
    static let night = Color(hex: 0x0B0717)
    static let deep = Color(hex: 0x140A2E)
    static let nebula = Color(hex: 0x2A1258)
    /// Il fondo del vetro: ferma le stelle, che dietro a una scritta
    /// sembrano polvere, e lascia passare la luce della nebulosa.
    static let pane = Color(hex: 0x1D0F3C).opacity(0.84)
    static let violet = Color(hex: 0x7D44F1)
    static let magenta = Color(hex: 0xE040FB)
    static let orange = Color(hex: 0xFF7A1A)
    static let coral = Color(hex: 0xF2604F)
    static let blue = Color(hex: 0x3B5BFF)
    static let lilac = Color(hex: 0xC9B5FF)
    static let peach = Color(hex: 0xFFC79A)
    static let periwinkle = Color(hex: 0x9FB0FF)
    static let green = Color(hex: 0x4ADE80)
    static let red = Color(hex: 0xFF6B6B)
    static let amber = Color(hex: 0xFFB454)

    /// «Avanti»: il pulsante che fa succedere le cose.
    static let warm = LinearGradient(colors: [orange, coral], startPoint: .leading, endPoint: .trailing)
    /// «Sei qui», e quello che dici tu.
    static let cool = LinearGradient(
        colors: [Color(hex: 0x6D3FE0), Color(hex: 0x9B34B4)], startPoint: .leading, endPoint: .trailing)
    /// Il pulsante che manda un messaggio.
    static let send = LinearGradient(
        colors: [violet, magenta], startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    /// `#RRGGBB`, come i colori dell'identità di un progetto.
    init?(hexText: String) {
        let digits = hexText.hasPrefix("#") ? String(hexText.dropFirst()) : hexText
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(hex: value)
    }
}

// MARK: - Disegni

/// I disegni che viaggiano con l'app (`Art/`): le copertine, «lei», i loghi
/// dei modelli.
@MainActor
enum Art {
    private static var loaded: [String: UIImage] = [:]

    private static var bundle: Bundle {
        #if SWIFT_PACKAGE
        return .module
        #else
        return .main
        #endif
    }

    static func image(_ name: String, type: String = "webp") -> UIImage? {
        if let known = loaded[name] { return known }
        guard let url = bundle.url(forResource: name, withExtension: type),
              let image = UIImage(contentsOfFile: url.path)
        else { return nil }
        loaded[name] = image
        return image
    }

    /// Il bordo di un disegno, pochi punti: stirato, ne continua lo sfondo.
    static func edge(_ name: String, _ side: Edge) -> UIImage? {
        let key = "\(name)#\(side.rawValue)"
        if let known = loaded[key] { return known }
        guard let drawing = image(name)?.cgImage else { return nil }
        let thin = 4
        let box: CGRect
        switch side {
        case .leading: box = CGRect(x: 0, y: 0, width: thin, height: drawing.height)
        case .trailing: box = CGRect(x: drawing.width - thin, y: 0, width: thin, height: drawing.height)
        case .top: box = CGRect(x: 0, y: 0, width: drawing.width, height: thin)
        case .bottom: box = CGRect(x: 0, y: drawing.height - thin, width: drawing.width, height: thin)
        }
        guard let strip = drawing.cropping(to: box) else { return nil }
        let image = UIImage(cgImage: strip)
        loaded[key] = image
        return image
    }
}

/// La copertina di quello che si crea. Riempie lo spazio che le si dà.
struct Cover: View {
    /// L'id della galleria (`reel`, `site`…).
    let art: String
    /// Il disegno si vede tutto e il suo sfondo arriva fino ai bordi: per
    /// uno spazio molto più largo, o più alto, del disegno.
    var whole = false

    private var file: String {
        Art.image("outcome-\(art)") == nil ? "outcome-blank" : "outcome-\(art)"
    }

    var body: some View {
        Color.clear
            .overlay {
                if let image = Art.image(file) {
                    if whole {
                        GeometryReader { proxy in fitted(image, in: proxy.size) }
                    } else {
                        Image(uiImage: image).resizable().scaledToFill()
                    }
                } else {
                    Neon.cool
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }

    private func fitted(_ image: UIImage, in space: CGSize) -> some View {
        let scale = min(space.width / image.size.width, space.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return ZStack {
            // Ogni metà continua il suo bordo; il disegno copre l'incontro.
            if space.width > size.width {
                HStack(spacing: 0) {
                    edge(.leading)
                    edge(.trailing)
                }
            } else {
                VStack(spacing: 0) {
                    edge(.top)
                    edge(.bottom)
                }
            }
            Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
        }
        .frame(width: space.width, height: space.height)
    }

    @ViewBuilder private func edge(_ side: Edge) -> some View {
        if let strip = Art.edge(file, side) { Image(uiImage: strip).resizable() }
    }
}

/// Il logo di chi ha fatto un modello, accanto al suo nome; un nome che non
/// si riconosce prende il chip.
struct ModelMark: View {
    let model: String?
    /// L'id del motore, quando il logo giusto è il suo.
    var engine: String?
    var size: CGFloat = 40

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
                    .padding(size * 0.16)
            } else {
                Image(systemName: "cpu")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(Neon.lilac)
            }
        }
        .frame(width: size, height: size)
        .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
        .accessibilityHidden(true)
    }

    private var image: UIImage? {
        if let maker = ModelBrand.logo(of: model) { return Art.image("model-\(maker)") }
        return engine == "ollama" ? Art.image("engine-ollama", type: "png") : nil
    }
}

/// Il simbolo e il nome di BrainiacPlus.
struct Brand: View {
    var nameShown = true

    var body: some View {
        HStack(spacing: 8) {
            if let mark = Art.image("brand-mark") {
                Image(uiImage: mark).resizable().scaledToFit().frame(height: 30)
            }
            if nameShown {
                HStack(spacing: 5) {
                    Text("BRAINIAC").fontWeight(.heavy)
                    Text("PLUS").fontWeight(.light).foregroundStyle(Neon.coral)
                }
                .font(.subheadline)
                .tracking(1)
                .lineLimit(1)
                .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("BrainiacPlus")
    }
}

/// «Lei», con la sua orbita. Capelli corti quando ti accoglie, lunghi mentre
/// pensa o conversa: la regola del computer.
struct Lei: View {
    enum Pose: String {
        case hello = "lei-saluto-corti"
        case idle = "lei-idle-corti"
        case thinking = "lei-pensiero-capelli"
        case talking = "lei-divina-capelli"
    }

    let pose: Pose
    var height: CGFloat = 260

    var body: some View {
        let width = height * 0.42
        let room = height * 0.7
        ZStack {
            // L'alone si spegne prima del bordo: più grande, si vedrebbe il
            // rettangolo che lo taglia.
            RadialGradient(
                colors: [Neon.coral.opacity(0.36), .clear], center: .center,
                startRadius: 0, endRadius: room / 2)
            orbit(from: 0.5, to: 1, width: width)
            if let image = Art.image(pose.rawValue) {
                Image(uiImage: image).resizable().scaledToFit().frame(height: height)
            }
            orbit(from: 0, to: 0.5, width: width)
            ForEach([-1.0, 1.0], id: \.self) { side in
                Circle()
                    .fill(Neon.coral)
                    .frame(width: 7, height: 7)
                    .offset(x: side * width * 0.72, y: -height * 0.09)
            }
        }
        .frame(width: room, height: height)
        .accessibilityHidden(true)
    }

    /// Mezza orbita: quella dietro si disegna prima di lei, quella davanti
    /// dopo.
    private func orbit(from start: CGFloat, to end: CGFloat, width: CGFloat) -> some View {
        Ellipse()
            .trim(from: start, to: end)
            .stroke(Neon.orange.opacity(0.85), lineWidth: 1.5)
            .frame(width: width * 1.44, height: height * 0.075)
            .offset(y: -height * 0.09)
    }
}

/// Quello che dice «lei».
struct Bubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(Neon.night.opacity(0.85), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Neon.orange.opacity(0.6), lineWidth: 1)
            }
    }
}

// MARK: - Il cielo

/// Dove sta il pezzo di cielo che una pagina disegna, dentro la finestra
/// intera: così la notte continua da una pagina alla barra accanto.
struct SkyPlace: Equatable, Sendable {
    var size = CGSize.zero
    var origin = CGPoint.zero
}

private struct SkyPlaceKey: EnvironmentKey {
    static let defaultValue = SkyPlace()
}

private struct PageIsRootKey: EnvironmentKey {
    static let defaultValue = false
}

private struct SheIsBesideKey: EnvironmentKey {
    static let defaultValue = false
}

private struct OnGlassKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var sky: SkyPlace {
        get { self[SkyPlaceKey.self] }
        set { self[SkyPlaceKey.self] = newValue }
    }

    /// La pagina è la prima della sua sezione: niente «indietro», titolo
    /// grande.
    var pageIsRoot: Bool {
        get { self[PageIsRootKey.self] }
        set { self[PageIsRootKey.self] = newValue }
    }

    /// «Lei» è già nella barra accanto: la pagina non la ripete.
    var sheIsBeside: Bool {
        get { self[SheIsBesideKey.self] }
        set { self[SheIsBesideKey.self] = newValue }
    }

    /// Dentro una scheda di vetro: il fondo che ferma le stelle c'è già.
    var onGlass: Bool {
        get { self[OnGlassKey.self] }
        set { self[OnGlassKey.self] = newValue }
    }
}

/// La notte di BrainiacPlus: nebulosa, due aloni ai bordi, stelle ferme.
struct CosmicBackdrop: View {
    @Environment(\.sky) private var sky

    private struct Star {
        let x: Double
        let y: Double
        let radius: Double
        let light: Double
        let tint: Int
    }

    /// Sempre le stesse stelle: un generatore col suo seme.
    private static let stars: [Star] = {
        var seed: UInt64 = 0x9E37_79B9
        func next() -> Double {
            seed = (seed &* 6_364_136_223_846_793_005) &+ 1_442_695_040_888_963_407
            return Double(seed >> 33) / Double(UInt64(1) << 31)
        }
        return (0..<90).map { index in
            Star(x: next(), y: next(), radius: 0.5 + next() * 0.9, light: 0.2 + next() * 0.5, tint: index % 5)
        }
    }()

    var body: some View {
        Canvas { context, size in
            let whole = sky.size == .zero ? size : sky.size
            var night = context
            night.translateBy(x: -sky.origin.x, y: -sky.origin.y)
            Self.paint(night, whole: whole, visible: CGRect(origin: sky.origin, size: size))
        }
        .background(Neon.night)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private static func paint(_ context: GraphicsContext, whole: CGSize, visible: CGRect) {
        let short = min(whole.width, whole.height)
        let nebula = Gradient(stops: [
            .init(color: Neon.nebula, location: 0),
            .init(color: Neon.deep, location: 0.45),
            .init(color: Neon.night, location: 1),
        ])
        context.fill(
            Path(visible),
            with: .radialGradient(
                nebula, center: CGPoint(x: whole.width / 2, y: whole.height * 0.25),
                startRadius: 0, endRadius: short * 1.3))
        glow(context, Neon.orange.opacity(0.34), at: CGPoint(x: 0, y: whole.height * 0.78), radius: 190)
        glow(context, Neon.magenta.opacity(0.3), at: CGPoint(x: whole.width, y: whole.height * 0.2), radius: 190)
        // Su uno schermo piccolo tutte insieme sarebbero una nevicata.
        let count = Int(whole.width * whole.height / 11_000)
        for star in stars.prefix(max(30, count)) {
            let center = CGPoint(x: star.x * whole.width, y: star.y * whole.height)
            guard visible.contains(center) else { continue }
            let tint = star.tint == 1 ? Neon.periwinkle : (star.tint == 3 ? Neon.peach : .white)
            if star.light > 0.64 {
                glow(context, tint.opacity(0.24), at: center, radius: star.radius * 5)
            }
            let dot = CGRect(
                x: center.x - star.radius, y: center.y - star.radius,
                width: star.radius * 2, height: star.radius * 2)
            context.fill(Path(ellipseIn: dot), with: .color(tint.opacity(star.light)))
        }
    }

    private static func glow(_ context: GraphicsContext, _ color: Color, at center: CGPoint, radius: CGFloat) {
        let box = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.fill(
            Path(ellipseIn: box),
            with: .radialGradient(
                Gradient(colors: [color, color.opacity(0)]), center: center, startRadius: 0, endRadius: radius))
    }
}

// MARK: - Vetro

extension View {
    /// Il vetro di una scheda.
    func glass(radius: CGFloat = 24, stroke: Color = .white.opacity(0.18)) -> some View {
        modifier(Glass(radius: radius, stroke: stroke))
    }

    /// Un campo in cui si scrive.
    func fieldGlass(radius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Neon.night.opacity(0.72), in: shape)
            .overlay { shape.strokeBorder(Neon.violet.opacity(0.55), lineWidth: 1).allowsHitTesting(false) }
    }

    /// Su uno schermo largo il testo non corre da un bordo all'altro: la
    /// colonna si ferma a [width] e sta al centro.
    func readableColumn(_ width: CGFloat = 640) -> some View {
        frame(maxWidth: width).frame(maxWidth: .infinity)
    }

    /// Una barra ferma in fondo: quello che scorre sotto sfuma nella notte
    /// invece di spuntarle intorno.
    func overNight() -> some View {
        background {
            LinearGradient(
                stops: [
                    .init(color: Neon.night.opacity(0), location: 0),
                    .init(color: Neon.night.opacity(0.94), location: 0.4),
                    .init(color: Neon.night, location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .padding(.top, -26)
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }

    /// La larghezza che la vista ha adesso.
    func readWidth(_ width: Binding<CGFloat>) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { width.wrappedValue = proxy.size.width }
                    .onChange(of: proxy.size.width) { width.wrappedValue = proxy.size.width }
            }
        }
    }
}

/// Il vetro: un fondo che ferma le stelle e la luce che scende da sinistra.
/// Una scheda dentro un'altra prende solo la luce.
private struct Glass: ViewModifier {
    let radius: CGFloat
    let stroke: Color

    @Environment(\.onGlass) private var onGlass

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .environment(\.onGlass, true)
            .background {
                ZStack {
                    if !onGlass { shape.fill(Neon.pane) }
                    shape.fill(LinearGradient(
                        colors: [.white.opacity(0.15), .white.opacity(0.07)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay { shape.strokeBorder(stroke, lineWidth: 1).allowsHitTesting(false) }
    }
}

/// Una scheda di vetro con il suo titolo.
struct GlassSection<Trailing: View, Content: View>: View {
    let title: String
    var symbol: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Neon.lilac)
                        .accessibilityHidden(true)
                }
                Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                trailing
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .glass()
    }
}

extension GlassSection where Trailing == EmptyView {
    init(title: String, symbol: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, symbol: symbol, trailing: { EmptyView() }, content: content)
    }
}

/// La riga che divide due voci di una scheda.
struct GlassDivider: View {
    var body: some View {
        Rectangle().fill(.white.opacity(0.1)).frame(height: 1).accessibilityHidden(true)
    }
}

/// Una scritta piccola sopra un titolo.
struct Eyebrow: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.bold))
            .tracking(1.2)
            .foregroundStyle(Neon.lilac)
    }
}

/// Il simbolo di una voce, nel suo quadrato di vetro.
struct SymbolTile: View {
    let symbol: String
    var tint: Color = Neon.lilac
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Una parola di stato: «In uso», «Da rivedere».
struct Tag: View {
    let text: String
    var tint: Color = Neon.lilac

    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(tint.opacity(0.16), in: Capsule())
    }
}

/// Una frase al posto di quello che non c'è.
struct Hint: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Un avviso: qualcosa non va, col motivo.
struct Warning: View {
    let text: String

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Neon.amber)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Neon.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Una barra che si riempie, da 0 a 1.
struct Bar: View {
    let value: Double
    var tint: AnyShapeStyle = AnyShapeStyle(Neon.warm)
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.white.opacity(0.14))
            Capsule().fill(tint).frame(width: proxy.size.width * min(1, max(0, value)))
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Pulsanti

/// I pulsanti di BrainiacPlus.
struct NeonButtonStyle: ButtonStyle {
    enum Kind { case warm, violet, quiet, danger }
    enum Size { case small, regular, large }

    var kind: Kind = .quiet
    var size: Size = .regular
    /// Largo quanto lo spazio che ha.
    var wide = false

    func makeBody(configuration: Configuration) -> some View {
        NeonButtonBody(configuration: configuration, style: self)
    }
}

extension ButtonStyle where Self == NeonButtonStyle {
    static func neon(
        _ kind: NeonButtonStyle.Kind = .quiet, _ size: NeonButtonStyle.Size = .regular, wide: Bool = false
    ) -> NeonButtonStyle {
        NeonButtonStyle(kind: kind, size: size, wide: wide)
    }
}

private struct NeonButtonBody: View {
    let configuration: ButtonStyleConfiguration
    let style: NeonButtonStyle

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(font)
            .foregroundStyle(style.kind == .danger ? Neon.red : .white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, sides)
            .frame(maxWidth: style.wide ? .infinity : nil, minHeight: height)
            .background { shape }
            .contentShape(Capsule())
            .offset(y: configuration.isPressed ? 2 : 0)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    @ViewBuilder private var shape: some View {
        switch style.kind {
        case .warm:
            ZStack {
                // Il gradino sotto, che si schiaccia quando si preme.
                Capsule().fill(Color(hex: 0x9A4A2C)).offset(y: configuration.isPressed ? 2 : 4)
                Capsule().fill(Neon.warm)
            }
        case .violet:
            Capsule().fill(Neon.cool)
        case .quiet:
            quiet(.white)
        case .danger:
            quiet(Neon.red)
        }
    }

    private func quiet(_ tint: Color) -> some View {
        Capsule()
            .fill(tint.opacity(configuration.isPressed ? 0.2 : 0.1))
            .overlay { Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 1) }
    }

    private var font: Font {
        switch style.size {
        case .small: return .subheadline.weight(.semibold)
        case .regular: return .body.weight(.semibold)
        case .large: return .headline.weight(.bold)
        }
    }

    private var sides: CGFloat {
        switch style.size {
        case .small: return 14
        case .regular: return 18
        case .large: return 26
        }
    }

    private var height: CGFloat {
        switch style.size {
        case .small: return 38
        case .regular: return 44
        case .large: return 52
        }
    }
}

/// Un pulsante tondo con solo il simbolo.
struct RoundButton: View {
    let title: String
    let symbol: String
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(selected ? .white : Neon.lilac)
                .frame(width: 44, height: 44)
                .background {
                    if selected {
                        Circle().fill(Neon.cool)
                    } else {
                        Circle().fill(.white.opacity(0.1))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Una scelta fra tante: accesa o spenta.
struct ChoiceChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    @Environment(\.onGlass) private var onGlass

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(minHeight: 40)
                .background {
                    ZStack {
                        if !onGlass { Capsule().fill(Neon.pane) }
                        Capsule().fill(selected ? Neon.coral.opacity(0.5) : .white.opacity(0.1))
                    }
                }
                .overlay {
                    Capsule().strokeBorder(selected ? Neon.coral : .white.opacity(0.18), lineWidth: 1)
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Le voci di un interruttore a più posti, in una pillola di vetro.
struct GlassPicker<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(selected ? Color.white : Color.white.opacity(0.7))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if selected { Capsule().fill(.white.opacity(0.22)) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Neon.night.opacity(0.72), in: Capsule())
        .overlay { Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false) }
    }
}

// MARK: - Pagina

/// Un comando in cima a una pagina: pulsante sulla prima pagina di una
/// sezione, icona nella barra di Apple su quelle dopo.
struct PageAction: Identifiable {
    let title: String
    let symbol: String
    var warm = false
    var disabled = false
    let run: () -> Void

    var id: String { title }
}

/// La cornice di ogni pagina: il cielo, il titolo, i comandi e il contenuto
/// che scorre. La prima pagina di una sezione ha il titolo grande; le altre
/// tengono la barra di Apple, col gesto per tornare indietro.
struct Page<Accessory: View, Content: View>: View {
    let title: String
    var subtitle: String?
    var actions: [PageAction] = []
    /// Quanto è larga al massimo la colonna del contenuto.
    var column: CGFloat = 1280
    var refresh: (@MainActor () async -> Void)?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    @Environment(\.pageIsRoot) private var isRoot
    @Environment(\.horizontalSizeClass) private var width

    private var side: CGFloat { width == .compact ? 16 : 24 }

    var body: some View {
        if isRoot {
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, side)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                    .readableColumn(column + side * 2)
                scroll(top: 10)
                    // Le schede sfumano sotto il titolo invece di tagliarsi.
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                .frame(height: 10)
                            Color.black
                        }
                        .ignoresSafeArea()
                    }
            }
            .background { CosmicBackdrop() }
            .toolbar(.hidden, for: .navigationBar)
        } else {
            scroll(top: 8)
                .background { CosmicBackdrop() }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        ForEach(actions) { action in
                            Button(action: action.run) { Label(action.title, systemImage: action.symbol) }
                                .disabled(action.disabled)
                        }
                    }
                }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.largeTitle.weight(.heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if width != .compact { accessory }
            ForEach(actions) { action in
                if width == .compact {
                    compactAction(action)
                } else {
                    Button(action: action.run) { Label(action.title, systemImage: action.symbol) }
                        .buttonStyle(.neon(action.warm ? .warm : .quiet))
                        .disabled(action.disabled)
                }
            }
        }
    }

    private func compactAction(_ action: PageAction) -> some View {
        Button(action: action.run) {
            Image(systemName: action.symbol)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background {
                    Circle().fill(action.warm ? AnyShapeStyle(Neon.warm) : AnyShapeStyle(.white.opacity(0.12)))
                }
        }
        .buttonStyle(.plain)
        .opacity(action.disabled ? 0.45 : 1)
        .disabled(action.disabled)
        .accessibilityLabel(action.title)
    }

    @ViewBuilder private func scroll(top: CGFloat) -> some View {
        let view = ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !isRoot {
                    if let subtitle { Hint(text: subtitle) }
                }
                if !isRoot || width == .compact { accessory }
                content
            }
            .padding(.horizontal, side)
            .padding(.top, top)
            .padding(.bottom, 24)
            .readableColumn(column + side * 2)
        }
        .scrollDismissesKeyboard(.interactively)
        if let refresh {
            view.refreshable { await refresh() }
        } else {
            view
        }
    }
}

extension Page where Accessory == EmptyView {
    init(
        title: String, subtitle: String? = nil, actions: [PageAction] = [], column: CGFloat = 1280,
        refresh: (@MainActor () async -> Void)? = nil, @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: title, subtitle: subtitle, actions: actions, column: column, refresh: refresh,
            accessory: { EmptyView() }, content: content)
    }
}

/// Due colonne dove ci stanno, una sotto l'altra dove no.
struct Columns<Leading: View, Trailing: View>: View {
    /// Da questa larghezza le colonne si affiancano.
    var from: CGFloat = 760
    /// Quanto spazio prende la prima, da 0 a 1.
    var share: CGFloat = 0.6
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    @State private var width: CGFloat = 0

    var body: some View {
        Group {
            if width >= from {
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 16) { leading }.frame(width: (width - 16) * share)
                    VStack(spacing: 16) { trailing }.frame(maxWidth: .infinity)
                }
            } else {
                VStack(spacing: 16) {
                    leading
                    trailing
                }
            }
        }
        .frame(maxWidth: .infinity)
        .readWidth($width)
    }
}

/// Schede affiancate che si dividono tutta la larghezza, anche quando sono
/// meno dei posti che ci starebbero.
struct FullGrid<Content: View>: View {
    let count: Int
    /// Quanto dev'essere larga almeno una scheda.
    let minimum: CGFloat
    @ViewBuilder var content: Content

    @State private var width: CGFloat = 0

    var body: some View {
        let places = max(1, min(count, Int((width + 16) / (minimum + 16))))
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: places),
            spacing: 16
        ) { content }
            .readWidth($width)
    }
}

/// Pezzi piccoli uno dopo l'altro, che vanno a capo dove non ci stanno.
struct Flow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let places = arrange(subviews, width: bounds.width).places
        for (subview, place) in zip(subviews, places) {
            subview.place(
                at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY),
                proposal: ProposedViewSize(place.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (places: [CGRect], size: CGSize) {
        var places: [CGRect] = []
        var size = CGSize.zero
        var x: CGFloat = 0
        var y: CGFloat = 0
        var tallest: CGFloat = 0
        for subview in subviews {
            let own = subview.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            if x > 0 && x + own.width > width {
                x = 0
                y += tallest + spacing
                tallest = 0
            }
            places.append(CGRect(origin: CGPoint(x: x, y: y), size: own))
            size.width = max(size.width, x + own.width)
            tallest = max(tallest, own.height)
            x += own.width + spacing
        }
        size.height = y + tallest
        return (places, size)
    }
}
#endif
