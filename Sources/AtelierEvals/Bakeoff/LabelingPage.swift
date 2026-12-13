import AtelierCore
import AtelierDesigner
import Foundation

/// Which of the sample's products a labeling page shows (decision 783).
public enum LabelingSet: String, Sendable, CaseIterable {
    /// The first twenty by `labelOrder`, across every kind: whether the task is workable.
    case pilot
    /// The other hundred, once the pilot's twenty are imported.
    case rest
    /// The first forty a run judged, each with the judge's attributes, marked right or wrong (decision 786).
    case attributes
    /// All 120 on one page, the pilot's twenty first, then the rest (decision 831).
    case labeling
    /// The top-up's products, `topup.json`, on one page of their own (decision 856).
    case topup

    /// The `labelOrder`s the set covers; the top-up's are its own, every one of them.
    public var orders: Range<Int> {
        switch self {
        case .pilot: 0..<20
        case .rest: 20..<120
        case .attributes: 0..<40
        case .labeling: 0..<120
        case .topup: 0..<Int.max
        }
    }

    /// The set whose `localStorage` entry the page writes: the labeling page writes the pilot's, so labels given on
    /// either show on both (decision 831).
    var storageSet: LabelingSet { self == .labeling ? .pilot : self }

    /// The sets whose entries a page reads, the newer label of each product kept: every style page reads the
    /// pilot's and the rest's, so a label given on any of them shows on the others.
    /// The top-up's products are on no other page, so its page reads its own entry alone.
    var readSets: [LabelingSet] {
        switch self {
        case .attributes, .topup: [self]
        case .pilot, .rest, .labeling: [.pilot, .rest]
        }
    }

    /// The set's name in the page's title and heading.
    var title: String { self == .topup ? "top-up" : rawValue }

    /// How long the set takes, from the suggestions design (section 4).
    var estimate: String {
        switch self {
        case .pilot: "about 20 to 30 minutes"
        case .rest: "about 1.5 to 2 hours"
        case .attributes: "about 10 to 15 minutes"
        case .labeling: "about 2 to 2.5 hours"
        case .topup: "about 1 to 1.5 hours"
        }
    }
}

public enum LabelingPageError: Error, Equatable, CustomStringConvertible {
    /// `rest` waits until every pilot product has a style label.
    case pilotNotLabeled(missing: Int)
    /// The top-up's page needs `bakeoff topup` first.
    case topUpNotDrawn
    /// The attribute check needs a run that has judged products.
    case runNotJudged(name: String)
    case unwritable(path: String, reason: String)
    case unreadable(path: String, reason: String)
    /// A style page's run judged under another vocabulary than the playbook's (decision 830).
    case vocabularyChanged(BakeoffVocabularyChange)

    public var description: String {
        switch self {
        case .pilotNotLabeled(let missing):
            "The pilot's labels are not all imported (\(missing) of 20 missing). Label the pilot page, export, run "
                + "`bakeoff import-labels`, and review the pilot before the rest."
        case .topUpNotDrawn: "There is no top-up yet; run `bakeoff topup` first."
        case .runNotJudged(let name):
            "The run \(name) has judged nothing yet; run `bakeoff judge --name \(name)` before checking its attributes."
        case .unwritable(let path, let reason): "The page could not be written to \(path): \(reason)"
        case .unreadable(let path, let reason): "\(path) does not read: \(reason)"
        case .vocabularyChanged(let change): change.description
        }
    }
}

/// The owner's labeling page (decision 783): one self-contained HTML file in the eval rating page's pattern (decision
/// 74), written beside the photos as `suggestions/bakeoff/label-<set>.html`. Per product its photo, name, brand, kind
/// and size in feet and inches; one choice of the profiles by title or "None of these", any others it also fits
/// (decision 830), one of three taste marks, and notes. Labels are kept in the browser's `localStorage`
/// as each is given, under the sample's seed and the set, the labeling page's under the pilot's, and every style page
/// reads the pilot's and the rest's (decision 831); "Export labels" downloads `labels.json` for
/// `bakeoff import-labels`. It names no absolute path: photos are relative.
public enum LabelingPage {
    /// The page for `set`, from `sample`, offering `profiles` in order.
    /// With `set` `attributes`, only the products `attributes` holds a judgment of, each shown with it.
    /// With `set` `topup`, the products of `topUp` instead of the sample's.
    /// On a style page, each product `suggestions` holds a judge's best-fit set of carries it, hidden until the owner
    /// picks (decision 832); an empty set is the judge's "None of these".
    public static func render(
        sample: BakeoffSample, set: LabelingSet, profiles: [DesignProfile], attributes: [String: StyleJudgment] = [:],
        suggestions: [String: Set<String>] = [:], topUp: BakeoffTopUp? = nil
    ) -> String {
        let source = set == .topup ? topUp?.sampleProducts ?? [] : sample.products
        let products = source.filter {
            set.orders.contains($0.labelOrder) && (set != .attributes || attributes[$0.listing.itemID] != nil)
        }
        .sorted { $0.labelOrder < $1.labelOrder }
        var html = """
            <!DOCTYPE html>
            <html lang="en-US">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>Drawing Room bake-off: label the \(set.title) set</title>
            <style>\(style)</style>
            </head>
            <body data-sample="\(sample.seed)" data-set="\(set.rawValue)" data-store="\(set.storageSet.rawValue)" \
            data-read="\(set.readSets.map(\.rawValue).joined(separator: ","))">
            <header>
            <h1>Label the \(set.title) set</h1>
            <p class="summary">\(products.count) products, \(set.estimate). <span id="done">0 of \(products.count) \
            labeled</span>. <button id="export" type="button">Export labels</button></p>
            <p>\(set == .attributes ? attributeIntro : styleIntro) Labels are kept in this browser as you go. Press <strong>Export \
            labels</strong> to download <code>labels.json</code>, then import it with \
            <code>just suggestions bakeoff import-labels &lt;labels.json&gt;</code>.</p>
            <details class="guide"><summary>The styles</summary><dl>

            """
        for profile in profiles {
            html += "<dt>\(escape(profile.title))</dt><dd>\(escape(profile.summary))</dd>\n"
        }
        html += "</dl></details>\n</header>\n<main>\n"
        for product in products {
            if set == .attributes, let judgment = attributes[product.listing.itemID] {
                html += attributeCard(product, judgment: judgment)
            } else {
                html += card(product, profiles: profiles, suggestion: suggestions[product.listing.itemID])
            }
        }
        html += "</main>\n<script>\(script)</script>\n</body>\n</html>\n"
        return html
    }

    static let styleIntro =
        "For each product, choose the one style it fits best, or <strong>None of these</strong>, any others it "
        + "also fits, and whether you would consider it for your home."

    static let attributeIntro =
        "For each product, say whether the judge's materials, visual weight, legs and ornament are right, all of "
        + "them, or wrong."

    /// One product's card for the attribute check: what the judge said, and Right or Wrong.
    static func attributeCard(_ product: BakeoffSample.Product, judgment: StyleJudgment) -> String {
        let listing = product.listing
        let item = escape(listing.itemID)
        let photo = escape("photos/\(BakeoffFolder.photoFileName(of: listing))")
        let materials = judgment.materials.isEmpty ? "none named" : judgment.materials.joined(separator: ", ")
        let legs =
            switch judgment.legs {
            case .exposed: "exposed legs"
            case .plinthOrSkirted: "a plinth or skirt"
            case .none: "no legs"
            }
        let ornament =
            switch judgment.ornament {
            case .none: "no ornament"
            case .some: "some ornament"
            case .much: "much ornament"
            }
        let said =
            "Materials: \(materials) · \(judgment.visualWeight.rawValue) visual weight · \(legs) · \(ornament)"
        return [
            "<article class=\"product\" data-item=\"\(item)\">",
            "<img src=\"\(photo)\" alt=\"\" loading=\"lazy\">",
            "<div class=\"about\">",
            "<h2>\(escape(listing.name ?? "Unnamed product"))</h2>",
            "<p class=\"meta\">\(escape(listing.brand ?? "No brand")) · \(escape(words(product.kind)))</p>",
            "<p class=\"judged\">\(escape(said))</p>",
            "<fieldset><legend>The judge's attributes</legend>",
            "<label><input type=\"radio\" name=\"right-\(item)\" value=\"true\"> <span>Right</span></label>",
            "<label><input type=\"radio\" name=\"right-\(item)\" value=\"false\"> <span>Wrong</span></label>",
            "</fieldset>",
            "</div>",
            "</article>",
        ].joined(separator: "\n") + "\n"
    }

    /// One product's card, with the judge's best fit when `suggestion` holds one.
    static func card(_ product: BakeoffSample.Product, profiles: [DesignProfile], suggestion: Set<String>? = nil)
        -> String
    {
        let listing = product.listing
        let item = escape(listing.itemID)
        let photo = escape("photos/\(BakeoffFolder.photoFileName(of: listing))")
        var lines: [String] = []
        lines.append("<article class=\"product\" data-item=\"\(item)\">")
        lines.append("<img src=\"\(photo)\" alt=\"\" loading=\"lazy\">")
        lines.append("<div class=\"about\">")
        lines.append("<h2>\(escape(listing.name ?? "Unnamed product"))</h2>")
        lines.append(
            "<p class=\"meta\">\(escape(listing.brand ?? "No brand")) · \(escape(words(product.kind))) · \(size(listing.size))</p>"
        )
        lines.append("<fieldset><legend>Fits best</legend>")
        for profile in profiles {
            lines.append(
                "<label><input type=\"radio\" name=\"fit-\(item)\" value=\"\(escape(profile.id))\"> "
                    + "<span>\(escape(profile.title))</span></label>")
        }
        lines.append(
            "<label><input type=\"radio\" name=\"fit-\(item)\" value=\"\(LabelExport.noneOfThese)\"> "
                + "<span>None of these</span></label>")
        lines.append("</fieldset>")
        // Any other profiles it also fits, for a product of more than one style (decision 830).
        lines.append("<fieldset class=\"tags\"><legend>Also fits</legend>")
        for profile in profiles {
            lines.append(
                "<label class=\"chip\"><input type=\"checkbox\" name=\"also-\(item)\" value=\"\(escape(profile.id))\"> "
                    + "<span>\(escape(profile.title))</span></label>")
        }
        lines.append("</fieldset>")
        if let suggestion {
            // Hidden until the owner picks; the script reveals it and marks agreement (decision 832).
            var seen: Set<String> = []
            let picked = profiles.filter { suggestion.contains($0.id) && seen.insert($0.id).inserted }
            let ids = picked.map(\.id)
            let titles = picked.map { escape($0.title) }
            let words = titles.isEmpty ? "None of these" : titles.joined(separator: ", ")
            lines.append(
                "<p class=\"suggestion\" data-suggestion=\"\(escape(ids.joined(separator: " ")))\" hidden>"
                    + "The model's pick: <strong>\(words)</strong> <span class=\"verdict\"></span></p>")
        }
        lines.append("<fieldset><legend>For your home</legend>")
        for (taste, title) in [
            (Taste.wouldConsider, "Would consider"), (.neutral, "Neutral"), (.wouldNot, "Would not"),
        ] {
            lines.append(
                "<label><input type=\"radio\" name=\"taste-\(item)\" value=\"\(taste.rawValue)\"> "
                    + "<span>\(title)</span></label>")
        }
        lines.append("</fieldset>")
        lines.append("<label class=\"notes\">Notes <textarea rows=\"2\"></textarea></label>")
        lines.append("</div>")
        lines.append("</article>")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Writes the page for `set` into `folder` and returns its address. `rest` is refused until every pilot product
    /// has a style label imported.
    /// `attributes` needs `run`, a run that has judged products, and shows its judgments; a style page given `run`
    /// carries its best fits, revealed after each pick (decision 832).
    @discardableResult
    /// A style page refuses a run judged under another vocabulary unless `allowVocabularyChange` (decision 830).
    public static func write(
        sample: BakeoffSample, set: LabelingSet, profiles: [DesignProfile], folder: BakeoffFolder, run: String? = nil,
        allowVocabularyChange: Bool = false
    ) throws(LabelingPageError) -> URL {
        var topUp: BakeoffTopUp?
        if set == .topup {
            do {
                topUp = try BakeoffTopUp.loadIfDrawn(folder)
            } catch {
                throw .unreadable(path: folder.topUp.path, reason: String(describing: error))
            }
            if topUp == nil { throw .topUpNotDrawn }
        }
        var attributes: [String: StyleJudgment] = [:]
        if set == .attributes {
            let name = run ?? ""
            let lines = (try? BakeoffCallLog(folder: folder.run(named: name)).judgments()) ?? []
            for line in lines where attributes[line.itemID] == nil { attributes[line.itemID] = line.judgment }
            if name.isEmpty || attributes.isEmpty { throw .runNotJudged(name: name) }
        }
        var suggestions: [String: Set<String>] = [:]
        if set != .attributes, let name = run {
            let lines = (try? BakeoffCallLog(folder: folder.run(named: name)).judgments()) ?? []
            var seen: Set<String> = []
            let order = profiles.map(\.id).filter { seen.insert($0).inserted }
            for line in lines where suggestions[line.itemID] == nil {
                suggestions[line.itemID] = BakeoffMetrics.bestFit(line.judgment, profileOrder: order)
            }
            if name.isEmpty || suggestions.isEmpty { throw .runNotJudged(name: name) }
            if !allowVocabularyChange {
                let found = (try? BakeoffProfiles.differences(run: name, in: folder, profiles: profiles)) ?? []
                if !found.isEmpty { throw .vocabularyChanged(BakeoffVocabularyChange(differences: [name: found])) }
            }
        }
        if set == .rest {
            let labels = (try? BakeoffLabels.load(folder)) ?? [:]
            let missing = sample.products.filter {
                LabelingSet.pilot.orders.contains($0.labelOrder) && labels[$0.listing.itemID]?.hasStyleLabel != true
            }.count
            if missing > 0 { throw .pilotNotLabeled(missing: missing) }
        }
        let url = folder.page(set.rawValue)
        do {
            try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
            let html = render(
                sample: sample, set: set, profiles: profiles, attributes: attributes, suggestions: suggestions,
                topUp: topUp)
            try Data(html.utf8).write(to: url, options: .atomic)
        } catch {
            throw .unwritable(path: url.path, reason: String(describing: error))
        }
        return url
    }

    /// A kind in words: "coffee table", "TV stand".
    public static func words(_ kind: FurnitureKind) -> String {
        switch kind {
        case .tvStand: return "TV stand"
        case .tv: return "TV"
        default:
            var text = ""
            for character in kind.rawValue {
                if character.isUppercase { text += " " + character.lowercased() } else { text.append(character) }
            }
            return text
        }
    }

    /// A size as `7′ 0″ wide × 3′ 2″ deep × 2′ 6″ high`, an unknown axis left out.
    static func size(_ size: BakeoffSize?) -> String {
        guard let size else { return "size unknown" }
        let parts = [(size.width, "wide"), (size.depth, "deep"), (size.height, "high")].compactMap { value, word in
            value.map { "\(Length.feetAndInches($0)) \(word)" }
        }
        return escape(parts.isEmpty ? "size unknown" : parts.joined(separator: " × "))
    }

    static func escape(_ text: String) -> String { HTMLReport.escape(text) }

    static let style = """
        :root { color-scheme: light dark; --bg: #f7f5f0; --surface: #fff; --text: #1c1b19; --muted: #6b675f;
          --border: #dcd7cc; --accent: #2f5d8a; }
        @media (prefers-color-scheme: dark) { :root { --bg: #161513; --surface: #201f1c; --text: #ece8df;
          --muted: #a39e93; --border: #3a3732; --accent: #8db7e0; } }
        body { margin: 0 auto; max-width: 980px; padding: 16px; background: var(--bg); color: var(--text);
          font: 15px/1.45 -apple-system, system-ui, sans-serif; }
        header { position: sticky; top: 0; background: var(--bg); padding-bottom: 8px; z-index: 1;
          border-bottom: 1px solid var(--border); }
        .summary { font-weight: 600; } button { font: inherit; padding: 4px 12px; margin-left: 8px; }
        .guide dt { font-weight: 600; margin-top: 6px; } .guide dd { margin: 0 0 0 1rem; color: var(--muted); }
        article.product { display: grid; grid-template-columns: 256px 1fr; gap: 16px; margin: 16px 0;
          padding: 12px; background: var(--surface); border: 1px solid var(--border); border-radius: 12px; }
        article.product.done { border-color: var(--accent); }
        article img { width: 256px; height: 256px; object-fit: contain; background: #fff; border-radius: 8px; }
        h2 { font-size: 1.05rem; margin: 0 0 4px; } .meta { color: var(--muted); margin: 0 0 8px; }
        fieldset { border: 1px solid var(--border); border-radius: 8px; margin: 0 0 8px; }
        fieldset label { display: inline-block; margin-right: 14px; white-space: nowrap; }
        .notes { display: block; color: var(--muted); } .judged { margin: 0 0 8px; }
        fieldset.tags label.chip { margin: 2px 4px 2px 0; padding: 1px 8px; border: 1px solid var(--border);
          border-radius: 999px; font-size: 0.85rem; cursor: pointer; }
        fieldset.tags label.chip input { position: absolute; opacity: 0; pointer-events: none; }
        fieldset.tags label.chip:has(input:checked) { background: var(--accent); border-color: var(--accent);
          color: var(--surface); }
        .suggestion { margin: 0 0 8px; padding: 4px 10px; border-left: 3px solid var(--border); }
        .suggestion.agree { border-left-color: #3c8a4a; } .suggestion.disagree { border-left-color: #b5651d; }
        .suggestion .verdict { color: var(--muted); }
        fieldset label.model-pick span { text-decoration: underline 2px var(--accent); text-underline-offset: 3px; }
        fieldset.tags label.chip:has(input:focus-visible) { outline: 2px solid var(--accent); outline-offset: 1px; }
        textarea { display: block; width: 100%; font: inherit; color: var(--text); background: var(--bg);
          border: 1px solid var(--border); border-radius: 8px; padding: 6px; box-sizing: border-box; }
        """

    static let script = """
        (function () {
          var prefix = "atelier-bakeoff-labels:" + document.body.dataset.sample + ":";
          var key = prefix + document.body.dataset.store;
          function load(name) {
            try { return JSON.parse(localStorage.getItem(name) || "{}") || {}; } catch (error) { return {}; }
          }
          // Two entries of one product, field by field: the newer's fields win, the older's fill what the newer lacks,
          // and a first pick made before the reveal, once set, is never lost (decisions 830 and 832).
          function merge(mine, theirs) {
            if (!mine) { return theirs; }
            if (!theirs) { return mine; }
            // On a tie the entry merged in wins: this tab's own change, made within the same millisecond.
            var theirsNewer = (theirs.labeledAt || "") >= (mine.labeledAt || "");
            var newer = theirsNewer ? theirs : mine, older = theirsNewer ? mine : theirs;
            var merged = Object.assign({}, older, newer);
            var first = older.pickedBeforeReveal === true ? older : newer.pickedBeforeReveal === true ? newer : null;
            if (first) { merged.pickedBeforeReveal = true; merged.firstPick = first.firstPick; }
            return merged;
          }
          function mergeInto(target, source) {
            Object.keys(source).forEach(function (item) { target[item] = merge(target[item], source[item]); });
            return target;
          }
          // This page's labels with those given on the other style pages, the stored ones read again each time, so
          // a tab left open never writes over labels another tab gave since.
          function stored() {
            var all = load(key);
            document.body.dataset.read.split(",").forEach(function (set) {
              if (set && prefix + set !== key) { mergeInto(all, load(prefix + set)); }
            });
            return all;
          }
          var saved = stored();
          var cards = Array.prototype.slice.call(document.querySelectorAll("article.product"));
          function done(entry) {
            if (!entry) { return false; }
            if (document.body.dataset.set === "attributes") { return typeof entry.attributesRight === "boolean"; }
            return !!entry.bestFit && !!entry.taste;
          }
          function fieldOf(name) {
            if (name.indexOf("fit-") === 0) { return "bestFit"; }
            if (name.indexOf("taste-") === 0) { return "taste"; }
            if (name.indexOf("right-") === 0) { return "attributesRight"; }
            return null;
          }
          function persist() {
            saved = mergeInto(stored(), saved);
            try { localStorage.setItem(key, JSON.stringify(saved)); } catch (error) { }
            var count = 0;
            cards.forEach(function (card) {
              var finished = done(saved[card.dataset.item]);
              card.classList.toggle("done", finished);
              if (finished) { count += 1; }
            });
            document.getElementById("done").textContent = count + " of " + cards.length + " labeled";
          }
          function record(card, change) {
            saved = mergeInto(stored(), saved);
            var entry = Object.assign({}, saved[card.dataset.item], change);
            entry.labeledAt = new Date().toISOString();
            saved[card.dataset.item] = entry;
            persist();
          }
          // The judge's best fit, shown once the owner has picked, beside their pick (decision 832).
          function reveal(card) {
            var suggestion = card.querySelector(".suggestion");
            if (!suggestion) { return; }
            var entry = saved[card.dataset.item] || {};
            var shown = !!entry.bestFit;
            var ids = suggestion.dataset.suggestion ? suggestion.dataset.suggestion.split(" ") : [];
            var agrees = entry.bestFit === "none" ? ids.length === 0 : ids.indexOf(entry.bestFit) !== -1;
            suggestion.hidden = !shown;
            suggestion.classList.toggle("agree", shown && agrees);
            suggestion.classList.toggle("disagree", shown && !agrees);
            var verdict = agrees ? "Agrees with yours." : "Differs from yours.";
            suggestion.querySelector(".verdict").textContent = shown ? verdict : "";
            card.querySelectorAll('input[name^="fit-"]').forEach(function (radio) {
              var theirs = ids.length === 0 ? radio.value === "none" : ids.indexOf(radio.value) !== -1;
              radio.parentNode.classList.toggle("model-pick", shown && theirs);
            });
          }
          cards.forEach(function (card) {
            var entry = saved[card.dataset.item] || {};
            var notes = card.querySelector("textarea");
            card.querySelectorAll('input[type="radio"]').forEach(function (radio) {
              var field = fieldOf(radio.name);
              if (field && entry[field] !== undefined && String(entry[field]) === radio.value) { radio.checked = true; }
            });
            card.querySelectorAll('input[type="checkbox"]').forEach(function (box) {
              // A label from before decision 830 was amended kept them as styleTags, the same IDs.
              var also = entry.alsoFits || entry.styleTags;
              box.checked = Array.isArray(also) && also.indexOf(box.value) !== -1;
            });
            reveal(card);
            if (notes) {
              notes.value = entry.notes || "";
              notes.addEventListener("input", function () { record(card, { notes: notes.value }); });
            }
            card.addEventListener("change", function (event) {
              var target = event.target;
              // What another tab gave since, so the first pick and also fits below read the latest label.
              saved = mergeInto(stored(), saved);
              if (target.type === "checkbox") {
                // Profiles the page does not offer, kept from the stored label rather than dropped.
                var before = saved[card.dataset.item] || {};
                var shown = [], tags = [];
                card.querySelectorAll('input[type="checkbox"]').forEach(function (box) {
                  shown.push(box.value);
                  if (box.checked) { tags.push(box.value); }
                });
                (before.alsoFits || before.styleTags || []).forEach(function (id) {
                  if (shown.indexOf(id) === -1 && tags.indexOf(id) === -1) { tags.push(id); }
                });
                record(card, { alsoFits: tags, styleTags: undefined });
                return;
              }
              var field = target.type === "radio" ? fieldOf(target.name) : null;
              if (!field) { return; }
              var change = {};
              change[field] = field === "attributesRight" ? target.value === "true" : target.value;
              var before = saved[card.dataset.item] || {};
              // The first pick, made before the judge's best fit was shown, is kept however the pick changes later.
              if (field === "bestFit" && card.querySelector(".suggestion") && !before.bestFit &&
                  before.pickedBeforeReveal === undefined) {
                change.pickedBeforeReveal = true;
                change.firstPick = target.value;
              }
              record(card, change);
              reveal(card);
            });
          });
          document.getElementById("export").addEventListener("click", function () {
            var labels = [];
            cards.forEach(function (card) {
              var entry = saved[card.dataset.item];
              if (!done(entry)) { return; }
              if (document.body.dataset.set === "attributes") {
                labels.push({ itemID: card.dataset.item, attributesRight: entry.attributesRight,
                  labeledAt: entry.labeledAt });
              } else {
                var label = { itemID: card.dataset.item, bestFit: entry.bestFit, taste: entry.taste,
                  notes: entry.notes || "", labeledAt: entry.labeledAt };
                var also = entry.alsoFits || entry.styleTags;
                if (Array.isArray(also) && also.length > 0) { label.alsoFits = also; }
                if (entry.pickedBeforeReveal === true && entry.firstPick) {
                  label.pickedBeforeReveal = true;
                  label.firstPick = entry.firstPick;
                }
                labels.push(label);
              }
            });
            var blob = new Blob([JSON.stringify(labels, null, 2)], { type: "application/json" });
            var link = document.createElement("a");
            link.href = URL.createObjectURL(blob);
            link.download = "labels.json";
            document.body.appendChild(link);
            link.click();
            link.remove();
            setTimeout(function () { URL.revokeObjectURL(link.href); }, 1000);
          });
          persist();
        })();
        """
}
