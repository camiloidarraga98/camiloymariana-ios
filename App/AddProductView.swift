import SwiftUI
import MercadoCore

@MainActor struct AddProductView: View {
    @Bindable var store: MercadoStore
    let isDemo: Bool
    @State private var name = ""
    @State private var category: String
    @State private var submittedError: String?
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    init(store: MercadoStore, initialCategory: String, isDemo: Bool) {
        self.store = store; self.isDemo = isDemo
        _category = State(initialValue: initialCategory)
    }
    private var valid: Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...80).contains(clean.count) && store.catalog.categories.contains { $0.key == category }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Producto") {
                    TextField("Nombre del producto", text: $name)
                        .textInputAutocapitalization(.sentences)
                        .focused($focused)
                        .accessibilityIdentifier("product-name")
                    if name.count > 80 {
                        Text("Usa hasta 80 caracteres.").font(.caption).foregroundStyle(Palette.terracotta)
                    }
                }
                Section("Categoría") {
                    Picker("Añadir en", selection: $category) {
                        ForEach(store.catalog.aisles) { aisle in
                            ForEach(aisle.categories) { item in
                                Text("\(Palette.aisleTitle(aisle.label)) · \(item.label)").tag(item.key)
                            }
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .accessibilityIdentifier("category-picker")
                }
                Section {
                    Text(isDemo ? "Estás en modo demo. Estos cambios son de ejemplo." : "El producto aparecerá en el catálogo compartido de la web y del iPhone.")
                        .font(.footnote).foregroundStyle(Palette.muted)
                }
            }
            .scrollContentBackground(.hidden).background(Palette.ivory)
            .navigationTitle("Añadir producto")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(store.isMutating)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancelar") { dismiss() }.disabled(store.isMutating)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        focused = false
                        Task {
                            if await store.createProduct(name: name, category: category) { dismiss() }
                            else { submittedError = store.errorMessage; store.errorMessage = nil }
                        }
                    } label: {
                        if store.isMutating { ProgressView() } else { Text("Añadir").bold() }
                    }
                    .disabled(!valid || store.isMutating || store.isLoading)
                    .accessibilityIdentifier("submit-product")
                }
            }
            .alert("No pudimos añadir el producto", isPresented: Binding(
                get: { submittedError != nil }, set: { if !$0 { submittedError = nil } }
            )) { Button("Entendido") { submittedError = nil } }
            message: { Text(submittedError ?? "") }
        }
        .tint(Palette.night)
        .task { focused = true }
    }
}
