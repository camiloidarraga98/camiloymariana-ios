import Foundation

/// GTINs remain strings. A UPC-A and the EAN-13 printed by some scanners
/// for that same item must resolve to one reference.
public struct RetailBarcode: Hashable, Codable, Sendable {
    public let value: String

    public init?(_ input: String, compressedUPC: Bool = false) {
        guard input.utf8.count <= 64 else { return nil }
        let code = input.filter { !$0.isWhitespace && $0 != "-" }
        guard [8, 12, 13, 14].contains(code.utf8.count),
              code.utf8.allSatisfy({ (48...57).contains($0) }),
              code.contains(where: { $0 != "0" }) else { return nil }
        var digits = Array(code.utf8).map { Int($0) - 48 }

        if compressedUPC {
            // UPC-E encodes zero runs in a UPC-A. Expand before checking the digit.
            guard digits.count == 8, digits[0] <= 1 else { return nil }
            let d = digits
            switch d[6] {
            case 0...2: digits = [d[0], d[1], d[2], d[6], 0, 0, 0, 0, d[3], d[4], d[5], d[7]]
            case 3: digits = [d[0], d[1], d[2], d[3], 0, 0, 0, 0, 0, d[4], d[5], d[7]]
            case 4: digits = [d[0], d[1], d[2], d[3], d[4], 0, 0, 0, 0, 0, d[5], d[7]]
            default: digits = [d[0], d[1], d[2], d[3], d[4], d[5], 0, 0, 0, 0, d[6], d[7]]
            }
        }
        let sum = digits.reversed().enumerated().reduce(0) { total, pair in
            total + pair.element * (pair.offset.isMultiple(of: 2) ? 1 : 3)
        }
        guard sum.isMultiple(of: 10) else { return nil }
        if digits.count == 12 { digits.insert(0, at: 0) }
        if digits.count == 14, digits[0] == 0 { digits.removeFirst() }
        value = digits.map(String.init).joined()
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let code = Self(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid GTIN")
        }
        self = code
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// Private to the iPhone. Several barcodes may point to the same catalog ID.
public struct ProductReference: Identifiable, Codable, Equatable, Sendable {
    public let barcode: RetailBarcode
    public let productID: String
    public let productName: String
    public let brand: String
    public let presentation: String
    public var id: String { barcode.value }
    public var label: String {
        let parts = [brand, presentation].filter { !$0.isEmpty }
        return parts.isEmpty ? barcode.value : parts.joined(separator: " · ")
    }

    public init?(barcode: RetailBarcode, product: Product, brand: String = "", presentation: String = "") {
        self.barcode = barcode
        productID = product.id
        productName = product.name
        self.brand = brand.trimmed
        self.presentation = presentation.trimmed
        guard isValid else { return nil }
    }

    var isValid: Bool {
        !productID.trimmed.isEmpty && !productName.trimmed.isEmpty &&
        brand.count <= 60 && presentation.count <= 80
    }
}

/// Another phone cannot silently add products to a selection under review.
public struct PurchaseSelection: Equatable, Sendable {
    public let items: [ShoppingEntry]
    public private(set) var selectedIDs: Set<String>

    public init(_ items: [ShoppingEntry]) {
        self.items = items
        let bought = items.filter(\.isBought)
        selectedIDs = Set((bought.isEmpty ? items : bought).map(\.id))
    }
    public var selected: [ShoppingEntry] { items.filter { selectedIDs.contains($0.id) } }

    public mutating func select(bought: Bool? = nil) {
        selectedIDs = Set(items.filter { bought == nil || $0.isBought == bought }.map(\.id))
    }
    public mutating func clear() { selectedIDs.removeAll() }
    public mutating func toggle(_ id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        if !selectedIDs.insert(id).inserted { selectedIDs.remove(id) }
    }
}
