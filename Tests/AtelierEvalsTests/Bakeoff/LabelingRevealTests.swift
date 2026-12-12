#if canImport(JavaScriptCore)
    import AtelierCore
    import AtelierDesigner
    import Foundation
    import JavaScriptCore
    import Testing

    @testable import AtelierEvals

    /// The labeling page's reveal of the judge's best fit (decision 832): the page's own script, run in JavaScriptCore
    /// over a small stand-in for the browser's document and storage, and its export imported.
    struct LabelingRevealTests {
        private let sample = BakeoffTestSupport.sample
        private let profiles = BakeoffTestSupport.profiles

        /// The judged product, and the one the run left out.
        private var judged: String { sample.products.first { $0.labelOrder == 0 }!.listing.itemID }
        private var unjudged: String { sample.products.first { $0.labelOrder == 1 }!.listing.itemID }

        /// The page with the judge calling the first shipped profile the judged product's best fit.
        private var html: String {
            LabelingPage.render(
                sample: sample, set: .labeling, profiles: profiles, suggestions: [judged: [profiles[0].id]])
        }

        /// The card's `data-suggestion`, or nil when the card carries none.
        private func suggestion(of item: String, in html: String) -> String? {
            let start = html.range(of: "data-item=\"\(item)\"")!.upperBound
            let card = html[start...]
            let end = card.range(of: "</article>")!.lowerBound
            let body = card[..<end]
            guard let found = body.range(of: "class=\"suggestion\" data-suggestion=\"") else { return nil }
            return String(body[found.upperBound...].prefix { $0 != "\"" })
        }

        /// A browser stand-in: elements with classes, datasets, listeners and children, `localStorage`, and an export
        /// that keeps the downloaded text.
        static let shim = """
            var exported = null;
            var store = {};
            var localStorage = { getItem: function (k) { return store.hasOwnProperty(k) ? store[k] : null; },
              setItem: function (k, v) { store[k] = String(v); } };
            function El(tag, props) {
              var self = this;
              this.tagName = tag; this.dataset = {}; this.children = []; this.listeners = {}; this.hidden = false;
              this.textContent = ""; this.classes = {}; this.parentNode = null; this.checked = false;
              this.classList = {
                toggle: function (c, on) { if (on === undefined) { on = !self.classes[c]; } self.classes[c] = !!on; },
                contains: function (c) { return !!self.classes[c]; },
                add: function (c) { self.classes[c] = true; } };
              Object.keys(props || {}).forEach(function (k) { self[k] = props[k]; });
            }
            El.prototype.append = function (child) { child.parentNode = this; this.children.push(child); return child; };
            El.prototype.addEventListener = function (t, f) { (this.listeners[t] = this.listeners[t] || []).push(f); };
            El.prototype.click = function () { (this.listeners.click || []).forEach(function (f) { f({}); }); };
            El.prototype.remove = function () {};
            function matches(e, sel) {
              if (sel === "article.product") { return e.tagName === "article" && e.classList.contains("product"); }
              if (sel.charAt(0) === ".") { return e.classList.contains(sel.slice(1)); }
              var type = /^input\\[type="(\\w+)"\\]$/.exec(sel);
              if (type) { return e.tagName === "input" && e.type === type[1]; }
              var prefix = /^input\\[name\\^="([^"]+)"\\]$/.exec(sel);
              if (prefix) { return e.tagName === "input" && e.name.indexOf(prefix[1]) === 0; }
              return e.tagName === sel;
            }
            El.prototype.querySelectorAll = function (sel) {
              var out = [];
              (function walk(e) { e.children.forEach(function (c) { if (matches(c, sel)) { out.push(c); } walk(c); }); })(this);
              return out;
            };
            El.prototype.querySelector = function (sel) { return this.querySelectorAll(sel)[0] || null; };
            var root = new El("html");
            var body = root.append(new El("body"));
            var done = body.append(new El("span", { id: "done" }));
            var exportButton = body.append(new El("button", { id: "export" }));
            var document = {
              body: body,
              querySelectorAll: function (s) { return root.querySelectorAll(s); },
              getElementById: function (id) { return id === "done" ? done : id === "export" ? exportButton : null; },
              createElement: function (t) { return new El(t); } };
            body.appendChild = function () {};
            function Blob(parts) { this.text = parts.join(""); }
            var URL = { createObjectURL: function (b) { exported = b.text; return "blob:made-up"; },
              revokeObjectURL: function () {} };
            function setTimeout() {}
            function addCard(item, fits, suggestion) {
              var card = body.append(new El("article", { tagName: "article" }));
              card.classList.add("product");
              card.dataset.item = item;
              fits.concat(["none"]).forEach(function (v) {
                var label = card.append(new El("label"));
                label.append(new El("input", { type: "radio", name: "fit-" + item, value: v }));
              });
              ["wouldConsider", "neutral", "wouldNot"].forEach(function (v) {
                var label = card.append(new El("label"));
                label.append(new El("input", { type: "radio", name: "taste-" + item, value: v }));
              });
              if (suggestion !== null) {
                var p = card.append(new El("p", { hidden: true }));
                p.classList.add("suggestion");
                p.dataset.suggestion = suggestion;
                var verdict = p.append(new El("span"));
                verdict.classList.add("verdict");
              }
              card.append(new El("textarea"));
              return card;
            }
            function choose(item, name, value) {
              var card = document.querySelectorAll("article.product").filter(function (c) {
                return c.dataset.item === item; })[0];
              var input = card.querySelectorAll("input").filter(function (i) {
                return i.name === name + "-" + item && i.value === value; })[0];
              input.checked = true;
              card.listeners.change.forEach(function (f) { f({ target: input }); });
            }
            function cardOf(item) {
              return document.querySelectorAll("article.product").filter(function (c) {
                return c.dataset.item === item; })[0];
            }
            """

        /// A context with the shim and the cards of `html` for `items`, its storage holding `stored`, the page's
        /// script run.
        private func page(
            _ html: String, set: LabelingSet, items: [String], stored: [String: String] = [:]
        ) throws -> JSContext {
            let context = try #require(JSContext())
            context.exceptionHandler = { _, exception in
                Issue.record("JavaScript: \(exception?.toString() ?? "unknown")")
            }
            context.evaluateScript(Self.shim)
            for (key, value) in stored {
                context.objectForKeyedSubscript("store").setObject(value, forKeyedSubscript: key as NSString)
            }
            context.evaluateScript(
                """
                body.dataset.sample = "\(sample.seed)"; body.dataset.set = "\(set.rawValue)";
                body.dataset.store = "\(set.storageSet.rawValue)";
                body.dataset.read = "\(set.readSets.map(\.rawValue).joined(separator: ","))";
                """)
            let fits = try String(decoding: JSONEncoder().encode(profiles.map(\.id)), as: UTF8.self)
            for item in items {
                let suggestion = suggestion(of: item, in: html).map { "\"\($0)\"" } ?? "null"
                context.evaluateScript("addCard(\"\(item)\", \(fits), \(suggestion));")
            }
            context.evaluateScript(LabelingPage.script)
            return context
        }

        @discardableResult
        private func value(_ context: JSContext, _ script: String) -> JSValue { context.evaluateScript(script) }

        @Test func theSuggestionIsHiddenUntilAPickThenShown() throws {
            let html = self.html
            #expect(html.contains("data-suggestion=\"\(profiles[0].id)\" hidden>"))
            let context = try page(html, set: .labeling, items: [judged])
            let shown = "cardOf(\"\(judged)\").querySelector(\".suggestion\")"
            #expect(value(context, "\(shown).hidden").toBool())
            // Picking the taste mark first reveals nothing.
            value(context, "choose(\"\(judged)\", \"taste\", \"neutral\")")
            #expect(value(context, "\(shown).hidden").toBool())
            // Picking "None of these" reveals the judge's pick, which differs.
            value(context, "choose(\"\(judged)\", \"fit\", \"none\")")
            #expect(!value(context, "\(shown).hidden").toBool())
            #expect(value(context, "\(shown).classList.contains(\"disagree\")").toBool())
            #expect(
                value(context, "\(shown).querySelector(\".verdict\").textContent").toString() == "Differs from yours.")
            // The judge's pick is marked beside the owner's.
            let marked = value(
                context,
                "cardOf(\"\(judged)\").querySelectorAll(\"label\").filter(function (l) { "
                    + "return l.classList.contains(\"model-pick\"); }).map(function (l) { return l.children[0].value; })"
                    + ".join(\",\")")
            #expect(marked.toString() == profiles[0].id)
            // Changing the pick to the judge's agrees, and keeps the first pick.
            value(context, "choose(\"\(judged)\", \"fit\", \"\(profiles[0].id)\")")
            #expect(value(context, "\(shown).classList.contains(\"agree\")").toBool())
            let entry = "JSON.parse(store[\"atelier-bakeoff-labels:\(sample.seed):pilot\"])[\"\(judged)\"]"
            #expect(value(context, "\(entry).firstPick").toString() == "none")
            #expect(value(context, "\(entry).pickedBeforeReveal").toBool())
            #expect(value(context, "\(entry).bestFit").toString() == profiles[0].id)
        }

        @Test func anUnjudgedProductShowsNothing() throws {
            let html = self.html
            #expect(suggestion(of: unjudged, in: html) == nil)
            // A page from no run carries no suggestion at all.
            #expect(
                !LabelingPage.render(sample: sample, set: .labeling, profiles: profiles).contains("data-suggestion"))
            let context = try page(html, set: .labeling, items: [unjudged])
            value(context, "choose(\"\(unjudged)\", \"fit\", \"\(profiles[1].id)\")")
            let entry = "JSON.parse(store[\"atelier-bakeoff-labels:\(sample.seed):pilot\"])[\"\(unjudged)\"]"
            #expect(value(context, "\(entry).bestFit").toString() == profiles[1].id)
            #expect(value(context, "\(entry).pickedBeforeReveal").isUndefined)
            #expect(value(context, "\(entry).firstPick").isUndefined)
        }

        @Test func theFirstPickSurvivesExportAndImport() throws {
            let folder = try BakeoffTestSupport.folder()
            defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
            let context = try page(html, set: .labeling, items: [judged, unjudged])
            value(context, "choose(\"\(judged)\", \"fit\", \"\(profiles[1].id)\")")
            value(context, "choose(\"\(judged)\", \"fit\", \"\(profiles[0].id)\")")
            value(context, "choose(\"\(judged)\", \"taste\", \"wouldConsider\")")
            value(context, "choose(\"\(unjudged)\", \"fit\", \"none\")")
            value(context, "choose(\"\(unjudged)\", \"taste\", \"wouldNot\")")
            value(context, "exportButton.click()")
            let exported = try #require(value(context, "exported").toString())
            let file = folder.dataDirectory.appending(path: "labels.json")
            try Data(exported.utf8).write(to: file)
            let entries = try ContractCoding.decoder.decode([LabelExport].self, from: Data(exported.utf8))
            #expect(entries.first { $0.itemID == judged }?.firstPick == profiles[1].id)
            try BakeoffLabels.import(
                from: file, into: folder, sample: sample, profileIDs: Set(profiles.map(\.id)))
            let labels = try BakeoffLabels.load(folder)
            let label = try #require(labels[judged])
            #expect(label.pickedBeforeReveal == true)
            #expect(label.firstPick == profiles[1].id)
            #expect(label.bestFit == profiles[0].id)
            #expect(label.gradedPick == profiles[1].id)
            let plain = try #require(labels[unjudged])
            #expect(plain.pickedBeforeReveal == nil)
            #expect(plain.gradedPick == nil)
        }

        @Test func thePilotPagesLabelsShowOnTheLabelingPage() throws {
            // A label given on the pilot page before the labeling page existed, in the pilot's storage.
            let key = "atelier-bakeoff-labels:\(sample.seed):pilot"
            let stored = """
                {"\(judged)": {"bestFit": "\(profiles[2].id)", "taste": "neutral", "labeledAt": "2026-12-11T18:00:00.000Z"}}
                """
            let context = try page(html, set: .labeling, items: [judged, unjudged], stored: [key: stored])
            let checked = value(
                context,
                "cardOf(\"\(judged)\").querySelectorAll(\"input\").filter(function (i) { return i.checked; })"
                    + ".map(function (i) { return i.value; }).join(\",\")")
            #expect(checked.toString() == "\(profiles[2].id),neutral")
            #expect(value(context, "done.textContent").toString() == "1 of 2 labeled")
            // Already picked, so the suggestion shows, with no first pick claimed for it.
            #expect(!value(context, "cardOf(\"\(judged)\").querySelector(\".suggestion\").hidden").toBool())
            value(context, "choose(\"\(judged)\", \"fit\", \"none\")")
            let entry = "JSON.parse(store[\"\(key)\"])[\"\(judged)\"]"
            #expect(value(context, "\(entry).pickedBeforeReveal").isUndefined)
        }
    }
#endif
