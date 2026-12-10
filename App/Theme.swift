import SwiftUI

enum Palette {
    static let night = Color(red: 28/255, green: 41/255, blue: 60/255)
    static let ivory = Color(red: 246/255, green: 244/255, blue: 239/255)
    static let brass = Color(red: 179/255, green: 154/255, blue: 104/255)
    static let olive = Color(red: 91/255, green: 106/255, blue: 65/255)
    static let terracotta = Color(red: 155/255, green: 83/255, blue: 61/255)
    static let muted = Color(red: 94/255, green: 99/255, blue: 103/255)
    static func aisle(_ label: String) -> Color { label.lowercased().hasPrefix("hogar") ? terracotta : olive }
    static func aisleTitle(_ label: String) -> String { label.lowercased().hasPrefix("hogar") ? "Hogar" : label }
}

@MainActor struct BrandHeader: View {
    let subtitle: String
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                monogram
                wordmark.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 10) {
                monogram
                wordmark.fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }

    private var monogram: some View {
        Text("C&M")
            .font(.system(.title3, design: .serif))
            .lineLimit(1).minimumScaleFactor(0.55)
            .foregroundStyle(Palette.night)
            .frame(width: 62, height: 62)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.brass, lineWidth: 1))
            .accessibilityHidden(true)
    }

    private var wordmark: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Camilo y Mariana").font(.system(.title2, design: .serif).weight(.medium))
            Text(subtitle).font(.subheadline).foregroundStyle(Palette.muted)
        }
    }
}
