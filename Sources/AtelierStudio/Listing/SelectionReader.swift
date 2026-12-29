import AtelierCore
import Foundation

/// The variant a person chose on a product page, read from what the page says of it (decision 542): the JSON-LD
/// variant its address names, the selection line under the title, its checked controls and its address's options.
/// Nothing is guessed: a variant the record does not list is no variant, and a hand is read only from the
/// configuration's options and the variant's name.
enum SelectionReader {
    /// Query keys that are never a product's option.
    static let ignoredQueryKeys: Set<String> = [
        "variant", "ref", "gclid", "fbclid", "msclkid", "piid", "sku", "id", "page", "q", "query", "search", "srsltid",
        "currency", "country", "region", "locale", "lang", "language", "source", "campaign",
    ]

    static func read(page: ProductPage, product: [String: Any]?, name: String?) -> (
        selection: ProductSelection?, variant: [String: Any]?, conflicting: Bool
    ) {
        var variant = product.flatMap { selectedVariant(page: page, product: $0) }
        // A variant whose values disagree with the controls the person checked is dropped: the address can lag behind
        // a choice made after the page loaded (decision 561).
        var conflicting = false
        if let found = variant, let name = ListingParser.text(found["name"]).map(ListingParser.clean),
            disagrees(
                variantValues(name), page.selectedControls ?? [],
                variants: ListingParser.flatten(product?["hasVariant"] ?? [Any]()).compactMap {
                    ListingParser.text($0["name"]).map { variantValues(ListingParser.clean($0)) }
                })
        {
            variant = nil
            conflicting = true
        }
        var options: [SelectedOption] = []
        var sources: [SelectionSource] = []
        func add(_ option: SelectedOption, from source: SelectionSource) {
            let value = ListingParser.clean(option.value)
            guard !value.isEmpty, value.count <= 120 else { return }
            if !sources.contains(source) { sources.append(source) }
            if let index = options.firstIndex(where: { $0.value.lowercased() == value.lowercased() }) {
                if options[index].name == nil, let name = option.name { options[index].name = name }
                if options[index].role == .other, option.role != .other { options[index].role = option.role }
                return
            }
            options.append(SelectedOption(name: option.name, value: value, role: option.role))
        }

        let variantName = variant.flatMap { ListingParser.text($0["name"]) }.map(ListingParser.clean)
        if let variantName {
            for value in variantValues(variantName) {
                add(SelectedOption(name: nil, value: value, role: role(name: nil, value: value)), from: .variant)
            }
        } else if variant != nil {
            sources.append(.variant)
        }

        let line = selectionLine(titleBlock: page.titleBlockText, visibleText: page.visibleText, name: name)
        for value in line {
            add(SelectedOption(name: nil, value: value, role: role(name: nil, value: value)), from: .selectionLine)
        }

        for control in page.selectedControls ?? [] {
            let group = ListingParser.clean(control.group)
            let option = SelectedOption(
                name: group.isEmpty ? nil : group, value: control.value,
                role: role(name: group.isEmpty ? nil : group, value: control.value))
            add(option, from: .controls)
        }

        // The address alone is weak evidence (a `color=oak` may name anything), so its options only add to a
        // selection the page spelled out.
        if !sources.isEmpty {
            let groups = (page.selectedControls ?? []).map { ListingParser.words($0.group) }
            for (key, value) in addressOptions(page.finalURL) where namesOption(key, value, groups: groups) {
                // A code ("MU040") names nothing a person reads, so it never takes a role (decision 564).
                let named = isCode(value) ? OptionRole.other : role(name: key, value: value)
                add(SelectedOption(name: key, value: value, role: named), from: .address)
            }
        }

        // A selection line names its fabric first; with no fabric named elsewhere, that first value is it, else the
        // first value of the variant or the line that names no role, grade or code (decision 564).
        if !options.contains(where: { $0.role == .fabric }) {
            let spelled = Set((line + (variantName.map(variantValues) ?? [])).map { $0.lowercased() })
            if let first = line.first,
                let index = options.firstIndex(where: {
                    $0.value.lowercased() == first.lowercased() && $0.role == .other && mayBeFabric($0.value)
                })
            {
                options[index].role = .fabric
            } else if let index = options.firstIndex(where: {
                $0.role == .other && spelled.contains($0.value.lowercased()) && mayBeFabric($0.value)
            }) {
                options[index].role = .fabric
            }
        }

        guard !options.isEmpty || variant != nil else { return (nil, nil, conflicting) }
        let handText = (options.filter { $0.role == .configuration }.map(\.value) + [variantName].compactMap { $0 })
            .joined(separator: " ; ")
        let selection = ProductSelection(
            options: options, handedness: Handedness.read(handText),
            variantSKU: variant.flatMap { ListingParser.text($0["sku"]) },
            variantURL: variant.flatMap(variantAddress), sources: sources,
            // Kept with the selection and never an identifier: only the group's identifiers match (decision 553).
            variantGTIN: variant.flatMap { node in
                ["gtin14", "gtin13", "gtin12", "gtin8", "gtin"].lazy.compactMap { ListingParser.text(node[$0]) }.first
            },
            variantMPN: variant.flatMap { ListingParser.text($0["mpn"]) })
        return (selection, variant, conflicting)
    }

    /// Whether a variant's values and the checked controls name different hands, leg finishes or sizes. A checked size
    /// that is another of the group's `variants`' values, and none of this one's, disagrees whatever the variant's name
    /// calls it: "Queen" in a name says no more of itself than "Oak" does (decision 2023).
    static func disagrees(
        _ values: [String], _ controls: [ProductPage.SelectedControl], variants: [[String]] = []
    ) -> Bool {
        let own = Set(values.map(sizeName))
        let others = Set(variants.joined().map(sizeName))
        let checked = controls.map { control in
            let group = ListingParser.clean(control.group)
            return (role: role(name: group.isEmpty ? nil : group, value: control.value), value: control.value)
        }
        for (role, value) in checked {
            let name = sizeName(value)
            if role == .size || !namedSizes(name).isEmpty, others.contains(name), !own.contains(name) { return true }
            switch role {
            case .configuration:
                let hand = Handedness.read(value)
                if let hand, let theirs = values.lazy.compactMap(Handedness.read).first, theirs != hand { return true }
            case .legs, .size:
                let same = values.filter { self.role(name: nil, value: $0) == role }
                if !same.isEmpty, !same.contains(where: { $0.lowercased() == value.lowercased() }) { return true }
            // A variant's name may give a fabric's grade rather than its name, so a fabric alone never disagrees.
            case .fabric, .other: continue
            }
        }
        return false
    }

    // MARK: The variant

    /// The `hasVariant` node the address's `variant` parameter names: by its `url`, its offer's `url` or its `@id`,
    /// else by its SKU; with no such parameter, the one variant whose address is this page's own, as a site that gives
    /// each size a page writes it (decision 1860); `nil` when none does.
    static func selectedVariant(page: ProductPage, product: [String: Any]) -> [String: Any]? {
        selectedVariant(address: page.finalURL, variants: ListingParser.flatten(product["hasVariant"] ?? [Any]()))
    }

    static func selectedVariant(address: String, variants: [[String: Any]]) -> [String: Any]? {
        guard let wanted = queryValue("variant", in: address), !wanted.isEmpty else {
            guard let own = ListingParser.imageKey(address, base: address) else { return nil }
            // Variants that share the page's path differ in their queries, which say nothing here.
            let here = variants.filter { node in
                addresses(of: node).contains { ListingParser.imageKey($0, base: address) == own }
            }
            return here.count == 1 && variants.count > 1 ? here[0] : nil
        }
        let byAddress = variants.first { node in
            addresses(of: node).contains { queryValue("variant", in: $0, base: address) == wanted }
        }
        return byAddress ?? variants.first { ListingParser.text($0["sku"]) == wanted }
    }

    static func addresses(of node: [String: Any]) -> [String] {
        var found = [node["url"], node["@id"]].compactMap { ListingParser.text($0) }
        let offers: [[String: Any]] =
            (node["offers"] as? [[String: Any]]) ?? (node["offers"] as? [String: Any]).map { [$0] } ?? []
        found += offers.compactMap { ListingParser.text($0["url"]) }
        return found
    }

    static func variantAddress(_ node: [String: Any]) -> String? {
        addresses(of: node).lazy.compactMap { raw in
            URL(string: raw).flatMap { $0.scheme == "https" || $0.scheme == "http" ? $0.absoluteString : nil }
        }.first
    }

    static func queryValue(_ key: String, in address: String, base: String? = nil) -> String? {
        let url = URL(string: address, relativeTo: base.flatMap { URL(string: $0) })
        guard let url, let components = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        return components.queryItems?.first { $0.name == key }?.value
    }

    /// A variant's option values: its name after " - ", split on " / ".
    static func variantValues(_ name: String) -> [String] {
        guard let range = name.range(of: " - ") else { return [] }
        return name[range.upperBound...].split(separator: "/").map {
            $0.trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
    }

    // MARK: The selection line

    /// The first run of at least two values separated by `·`, `•`, `|` or `/`, on separate lines or on one: in the
    /// title block, else in the 30 visible lines after the product's name, without the sections showing other products.
    static func selectionLine(titleBlock: String?, visibleText: String, name: String?) -> [String] {
        var lines: [String]
        if let titleBlock {
            lines = titleBlock.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        } else {
            let all = ListingParser.ownText(visibleText).split(whereSeparator: \.isNewline).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard let name, let start = all.firstIndex(where: { ListingParser.clean($0) == name }) else { return [] }
            lines = Array(all[(start + 1)...].prefix(30))
        }
        lines = lines.filter { !$0.isEmpty }
        let separators: Set<Character> = ["·", "•", "|", "/"]
        func isSeparator(_ line: String) -> Bool { !line.isEmpty && line.allSatisfy { separators.contains($0) } }
        var index = 0
        while index < lines.count {
            let line = lines[index]
            for mark in [" · ", " • ", " | "] where line.contains(mark) {
                let parts = line.components(separatedBy: mark).map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && isOption($0) }
                if parts.count >= 2 { return parts }
            }
            if !isSeparator(line), index + 2 < lines.count, isSeparator(lines[index + 1]) {
                var run = [line]
                var next = index + 1
                while next + 1 < lines.count, isSeparator(lines[next]), !isSeparator(lines[next + 1]) {
                    run.append(lines[next + 1])
                    next += 2
                }
                run = run.filter(isOption)
                // The page's trail of sections ("Home / Chairs / …") is no selection (decision 1860).
                if run.first?.lowercased() == "home" {
                    index = next
                    continue
                }
                if run.count >= 2 { return run }
            }
            index += 1
        }
        return []
    }

    /// Words of a size, a bed's or a seat count's, which never name a fabric (decision 604).
    static let sizeWords: Set<String> = [
        "twin", "full", "queen", "king", "california", "small", "medium", "large", "xl", "xxl", "petite", "oversized",
        "standard", "seat", "seats", "seater", "piece", "pieces",
    ]

    /// The words that name one size of a bed or a rug among several.
    private static let sizeNameWords: Set<String> = [
        "twin", "full", "queen", "king", "california", "small", "medium", "large", "xl", "xxl",
    ]

    /// `text`'s lowercased words, "Cal King" as "california king", and "full grain" or "full length", which name no size,
    /// left out.
    static func words(_ text: String) -> String {
        ListingParser.words(text).replacing(#/\bcal\b/#, with: "california")
            .replacing(#/\bfull (grain|length|aniline|service)\b/#, with: "")
    }

    /// An option's or a heading's words as a page's list of sizes names them: "King Size", "King (76" x 80")" and "King -
    /// $1,299" are "king", and `84 in` is "84" (decision 2022).
    static func sizeName(_ value: String) -> String {
        let bare = value.replacing(#/[+–-]?\s*[$€£]\s*[0-9][0-9.,]*/#, with: " ")
        let outside = bare.replacing(#/\([^)]*\)/#, with: " ")
        let all = words(outside.contains { $0.isLetter || $0.isNumber } ? outside : bare).split(separator: " ")
        let telling = all.filter { !plainSizeWords.contains(String($0)) }
        return (telling.isEmpty ? all : telling).joined(separator: " ")
    }

    private static let plainSizeWords: Set<String> = [
        "size", "bed", "mattress", "dimensions", "dimension", "overall", "product", "in", "inch", "inches",
    ]

    /// The names a run's label gives: the whole of it, and each part of "Queen / King" or "Queen & King".
    static func sizeNames(inLabel label: String) -> [String] {
        ([label] + label.split { "/&,:".contains($0) }.map(String.init)).map(sizeName).filter { !$0.isEmpty }
    }

    /// The size words among `name`'s words, `sizeName`'s or `words`': "california king" gives both.
    static func namedSizes(_ name: String) -> Set<String> {
        Set(name.split(separator: " ").map(String.init)).intersection(sizeNameWords)
    }

    /// Whether `name` is size words and nothing else.
    static func isOnlySizes(_ name: String) -> Bool {
        !name.isEmpty && name.split(separator: " ").allSatisfy { sizeNameWords.contains(String($0)) }
    }

    /// Whether `value` may be the fabric the fallback takes (decision 564): not a code or a grade, and naming no kind
    /// of product and no size ("Queen", "Large", "3-Seat Sofa"; decision 604).
    static func mayBeFabric(_ value: String) -> Bool {
        guard !isCode(value), value.firstMatch(of: #/(?i)^grade\b/#) == nil else { return false }
        let words = Set(ListingParser.words(value).split(separator: " ").map(String.init))
        return words.isDisjoint(with: PhotoText.productNouns) && words.isDisjoint(with: sizeWords)
    }

    /// Whether `value` is a code, letters then digits with no space ("MU040", "G20").
    static func isCode(_ value: String) -> Bool {
        value.firstMatch(of: #/^[A-Za-z]{1,4}-?\d{2,}$/#) != nil
    }

    /// Whether a selection line's part can be an option: not a bare number, a price, or a count of reviews or stars
    /// (decision 562).
    static func isOption(_ part: String) -> Bool {
        let lower = part.lowercased()
        if lower.firstMatch(of: #/^[\d\s.,/]+$/#) != nil { return false }
        if lower.firstMatch(of: #/[$€£¥]\s*\d|\d\s*(usd|eur|gbp)\b/#) != nil { return false }
        if lower.firstMatch(of: #/\b(reviews?|ratings?|stars?|out of \d)\b/#) != nil { return false }
        return true
    }

    // MARK: The address

    /// Whether an address's `key` or its value names an option: the key is a word of a control's group on the page or one
    /// that names a role ("color", "legs"), or the value alone is a hand, a leg finish or a size. Anything else, a
    /// search engine's code or a currency, is the site's own business (decision 2029).
    static func namesOption(_ key: String, _ value: String, groups: [String]) -> Bool {
        let words = ListingParser.words(key)
        if words.count >= 3, groups.contains(where: { " \($0) ".contains(" \(words) ") }) { return true }
        return role(name: key, value: "") != .other || role(name: nil, value: value) != .other
    }

    /// The address's query values that are words (a letter, no run of six digits), with their keys as names.
    static func addressOptions(_ address: String) -> [(String, String)] {
        guard let items = URLComponents(string: address)?.queryItems else { return [] }
        return items.compactMap { item in
            let key = item.name.lowercased()
            guard !ignoredQueryKeys.contains(key), !key.hasPrefix("utm_"), let value = item.value,
                value.contains(where: \.isLetter), value.firstMatch(of: #/\d{6}/#) == nil
            else { return nil }
            let name =
                item.name.split(separator: ".").last.map {
                    $0.replacingOccurrences(of: "_", with: " ")
                } ?? item.name
            return (name, value)
        }
    }

    // MARK: Roles

    /// What an option chooses: by its name, else by its value (a hand is a configuration, a built-in wood or metal
    /// finish is legs, a length is a size), else `other`.
    static func role(name: String?, value: String) -> OptionRole {
        // A value naming a fabric or a material ("Walnut Velvet", "Ebony Bouclé") is never the legs' (decision 555).
        let material = namesMaterial(value)
        if let name = name?.lowercased() {
            if name.firstMatch(of: #/\b(legs?|base|feet|foot|finish)\b/#) != nil { return material ? .other : .legs }
            if name.firstMatch(of: #/(cover|fabric|upholster|colou?r|leather|material|textile)/#) != nil {
                return .fabric
            }
            if name.firstMatch(of: #/(arm height|size|depth|width|length|seat height)/#) != nil { return .size }
            if name.firstMatch(of: #/(configuration|orientation|layout|arrangement)/#) != nil {
                return .configuration
            }
        }
        if Handedness.read(value) != nil { return .configuration }
        if !material, let finish = BuiltInFinish.match(value), !finish.isPlainColor { return .legs }
        if value.firstMatch(of: #/\d+(\.\d+)?\s*("|”|″|in\b|inch|cm\b|mm\b|ft\b|')/#) != nil { return .size }
        return .other
    }

    /// Whether `value` names a fabric or an upholstery material.
    static func namesMaterial(_ value: String) -> Bool {
        value.lowercased().firstMatch(
            of:
                #/\b(velvet|boucl[eé]|linen|leather|chenille|tweed|wool|cotton|fabric|weave|woven|twill|canvas|suede|mohair|corduroy|microfiber|polyester|sherpa|felt|performance|upholster\w*)\b/#
        ) != nil
    }
}
