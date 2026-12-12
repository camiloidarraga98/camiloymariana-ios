import SwiftUI

enum Palette {
    static let night = Color(red: 28/255, green: 41/255, blue: 60/255)
    static let ivory = Color(red: 246/255, green: 244/255, blue: 239/255)
    static let porcelain = Color(red: 1, green: 253/255, blue: 249/255)
    static let brass = Color(red: 179/255, green: 154/255, blue: 104/255)
    static let champagne = Color(red: 238/255, green: 215/255, blue: 169/255)
    static let olive = Color(red: 75/255, green: 93/255, blue: 54/255)
    static let terracotta = Color(red: 142/255, green: 72/255, blue: 51/255)
    static let muted = Color(red: 94/255, green: 99/255, blue: 103/255)
    static let line = Color(red: 226/255, green: 221/255, blue: 211/255)
    static func aisle(_ label: String) -> Color { label.lowercased().hasPrefix("hogar") ? terracotta : olive }
    static func aisleTitle(_ label: String) -> String { label.lowercased().hasPrefix("hogar") ? "Hogar" : label }
}

// Set both colors inside the label so a surrounding List's foregroundStyle
// cannot turn the title or the icon navy on navy.
struct MarketActionStyle: ButtonStyle {
    let fill: Color
    @Environment(\.isEnabled) private var isEnabled
    init(fill: Color = Palette.night) { self.fill = fill }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return configuration.label
            .labelStyle(.titleAndIcon)
            .fontWeight(.semibold)
            .multilineTextAlignment(.center)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isEnabled ? Palette.porcelain : Palette.night)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .frame(minHeight: 48)
            .background(isEnabled ? fill : Palette.line, in: shape)
            .overlay { if configuration.isPressed { shape.fill(.black.opacity(0.12)) } }
            .contentShape(shape)
    }
}

// Shared 4 × 4 illustration sheet. The demo has fewer categories, so use
// the server's stable keys, never the current filtered row position.
struct MarketArt: View {
    let key: String
    let size: CGFloat

    private var tile: Int {
        if key == "list" { return 15 }
        let keys = key.split(separator: ":")
        guard keys.count == 2, let index = Int(keys[1]), index >= 0 else { return 14 }
        if keys[0] == "0", index < 8 { return index }
        if keys[0] == "1", index < 6 { return index + 8 }
        return 14
    }

    var body: some View {
        Image("Categorias")
            .resizable()
            .frame(width: size * 4, height: size * 4)
            .offset(x: -CGFloat(tile % 4) * size, y: -CGFloat(tile / 4) * size)
            .frame(width: size, height: size, alignment: .topLeading)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct MarketWordmark: View {
    var body: some View {
        HStack(spacing: 7) {
            Image("Monograma").resizable().scaledToFit().frame(width: 34, height: 28)
            Text("Camilo y Mariana").font(.system(.headline, design: .serif).weight(.medium))
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .foregroundStyle(Palette.night)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Camilo y Mariana")
    }
}

struct BrandHeader: View {
    var title = "Mercado"
    let subtitle: String
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.custom("Georgia", size: 32, relativeTo: .largeTitle))
                    .foregroundStyle(Palette.porcelain)
                Text(subtitle).font(.custom("Georgia-Italic", size: 26, relativeTo: .title2))
                    .foregroundStyle(Palette.champagne)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 18).padding(.leading, 18)
            .layoutPriority(1)
            if textSize.isAccessibilitySize {
                Spacer(minLength: 0)
            } else {
                Color.clear.frame(minWidth: 0, maxWidth: 320, minHeight: 108)
                    .overlay(alignment: .bottomTrailing) {
                        Image("Mercado").resizable().scaledToFit()
                            .scaleEffect(1.1, anchor: .leading)
                            .accessibilityHidden(true)
                    }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
        .background(LinearGradient(colors: [Palette.night, Color(red: 0.16, green: 0.25, blue: 0.32)],
                                   startPoint: .leading, endPoint: .trailing))
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
