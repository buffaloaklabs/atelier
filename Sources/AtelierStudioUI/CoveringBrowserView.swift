#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The covering sheet's catalog, in the fields' place while it is open (decision 2132): the products of one kind of
    /// covering as swatches under their family's name, narrowed by words and an opacity. Choosing one fills the fields.
    struct CoveringBrowserView: View {
        let model: StudioModel
        @Binding var browsing: CoveringBrowsing
        /// The product the covering has now.
        let selected: CoveringProduct?
        let isTaking: Bool
        let choose: (CoveringCatalogProduct) -> Void
        @Environment(\.studioColors) private var colors

        static let swatchSize = CGSize(width: 88, height: 66)

        var body: some View {
            let catalogs = model.coveringCatalogScan.catalogs
            let families = browsing.browse.families(in: catalogs)
            let makers = makers(in: catalogs)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if !browsing.isDrapery {
                        Picker("Type", selection: $browsing.browse.type) {
                            ForEach(types(in: catalogs), id: \.self) { type in
                                Text(CoveringText.type(type)).tag(type)
                            }
                        }
                        .fixedSize()
                    }
                    Picker("Opacity", selection: $browsing.browse.opacity) {
                        Text("Any opacity").tag(CoveringOpacity?.none)
                        ForEach(CoveringOpacity.allCases, id: \.self) { opacity in
                            Text(CoveringText.opacity(opacity)).tag(Optional(opacity))
                        }
                    }
                    .fixedSize()
                    if makers.count > 1 {
                        Picker("Maker", selection: $browsing.browse.maker) {
                            Text("Any maker").tag(String?.none)
                            ForEach(makers, id: \.self) { maker in Text(maker).tag(Optional(maker)) }
                        }
                        .frame(maxWidth: 160)
                    }
                    TextField("Search", text: $browsing.browse.search, prompt: Text("Search by name or color"))
                        .textFieldStyle(.roundedBorder)
                }
                .labelsHidden()
                Text(CoveringText.productCount(families.reduce(0) { $0 + $1.products.count }))
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(families) { family in section(family) }
                    }
                    .padding(2)
                    .padding(.trailing, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(isTaking)
            }
        }

        /// The kinds held, with the one shown when no catalog holds it.
        private func types(in catalogs: [CoveringCatalog]) -> [CoveringType] {
            let held = CoveringBrowse.types(in: catalogs)
            return held.contains(browsing.browse.type) ? held : [browsing.browse.type] + held
        }

        /// The makers of the kind shown, with the one chosen when it makes none.
        private func makers(in catalogs: [CoveringCatalog]) -> [String] {
            let held = CoveringBrowse.makers(of: browsing.browse.type, in: catalogs)
            guard let chosen = browsing.browse.maker, !held.contains(chosen) else { return held }
            return [chosen] + held
        }

        private func section(_ family: CoveringBrowse.Family) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(family.name).font(.callout.weight(.medium)).foregroundStyle(colors.text)
                    Text(family.maker).font(.caption).foregroundStyle(colors.secondaryText)
                }
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: Self.swatchSize.width), spacing: 10, alignment: .top)],
                    alignment: .leading, spacing: 10
                ) {
                    ForEach(family.products) { product in cell(product) }
                }
            }
        }

        private func cell(_ product: CoveringCatalogProduct) -> some View {
            let isSelected = product.product == selected
            let name = product.entry.colorName ?? product.entry.name
            let details = [name, CoveringText.light(product.entry)].compactMap { $0 }
            return Button {
                choose(product)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    CoveringSwatchView(model: model, product: product)
                        .frame(width: Self.swatchSize.width, height: Self.swatchSize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay {
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(isSelected ? colors.accent : colors.border, lineWidth: isSelected ? 2 : 1)
                        }
                    Text(name).font(.caption).foregroundStyle(colors.text).lineLimit(2)
                        .frame(width: Self.swatchSize.width, alignment: .leading)
                    if let light = CoveringText.light(product.entry) {
                        Text(light).font(.caption2).foregroundStyle(colors.secondaryText).lineLimit(2)
                            .frame(width: Self.swatchSize.width, alignment: .leading)
                    }
                }
            }
            .buttonStyle(.plain)
            .help(([product.entry.name] + details.dropFirst()).joined(separator: " · "))
            .accessibilityLabel(details.joined(separator: ", "))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
    }

    /// A product's swatch, else its color.
    struct CoveringSwatchView: View {
        let model: StudioModel
        let product: CoveringCatalogProduct
        @Environment(\.studioColors) private var colors

        var body: some View {
            let image = model.coveringSwatches.image(for: product, in: model.coveringCatalogSource)
            ZStack {
                if let color = product.entry.color {
                    FinishChip.swatch(color)
                } else {
                    colors.border
                }
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                }
            }
            .frame(minWidth: 0, minHeight: 0)
            .clipped()
        }
    }
#endif
