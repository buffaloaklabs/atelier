import AtelierCore
import Foundation

/// A finish form filled from a paint color's page (decision 838), with what the sheet says about it. Nothing is saved:
/// the person reviews the form and saves as usual.
public struct PaintImport: Sendable, Equatable {
    public var form: FinishForm
    /// What the sheet shows under the import: where the LRV came from and how the page's figure differs.
    public var notes: [String]
    /// The LRV computed from the color, offered in place of one the person typed, which the import keeps.
    public var offeredLRV: String?

    public init(form: FinishForm, notes: [String], offeredLRV: String?) {
        self.form = form
        self.notes = notes
        self.offeredLRV = offeredLRV
    }

    /// The points a page's LRV may differ from the computed one before the sheet says so.
    public static let lrvTolerance = 3.0
}

extension FinishForm {
    /// The form with `paint`'s color, label and kind (paint), and an LRV computed from the color as `100 × Y` rounded
    /// to whole numbers (decision 838). The color is the hex when the page gives one, entered as hex, with the L*a*b*
    /// fields holding the hex's own conversion, so switching the entry keeps the color; else the page's L*a*b*. The page's own LRV figure is never taken: when it is more than
    /// `PaintImport.lrvTolerance` from the computed one, a note says so, and says it is the page's L* when it matches
    /// that. An LRV the person already typed is kept, and the computed one offered. The image is kept.
    public func importing(_ paint: PaintColor) -> PaintImport {
        var form = self
        form.kind = .paint
        if let label = paint.label { form.name = label }
        // With a hex, the L*a*b* fields hold the hex's own conversion to a hundredth, never the page's L*a*b*, so
        // switching the entry shows the same color.
        if let lab = paint.hex != nil ? paint.color.map(Self.hundredths) : paint.lab {
            form.l = Self.text(lab.l)
            form.a = Self.text(lab.a)
            form.b = Self.text(lab.b)
        }
        if let hex = paint.hex {
            form.entry = .hex
            form.hex = hex
        } else {
            form.entry = .lab
        }
        var notes: [String] = []
        var offered: String?
        if let color = paint.color {
            let exact = color.relativeLuminance * 100
            let computed = Self.text(exact.rounded())
            let typed = lrv.trimmingCharacters(in: .whitespaces)
            // Compared as numbers: "16.0" or "16" typed is the computed 16.
            if typed.isEmpty || Double(typed) == exact.rounded() {
                form.lrv = computed
                notes.append("LRV \(computed) is computed from the color.")
            } else {
                offered = computed
                notes.append("Your LRV \(typed) is kept; the color gives \(computed).")
            }
            if let page = paint.pageLRV, abs(page - exact) > PaintImport.lrvTolerance {
                let shown = Self.text(page)
                if abs(page - color.l) <= 1 {
                    notes.append("The page's LRV \(shown) is its L* (lightness), not a reflectance, so it is not used.")
                } else {
                    notes.append("The page gives LRV \(shown), which does not match its color, so it is not used.")
                }
            }
        }
        notes.append("The page's color is a screen value, approximate.")
        return PaintImport(form: form, notes: notes, offeredLRV: offered)
    }

    private static func hundredths(_ color: LabColor) -> LabColor {
        func round(_ value: Double) -> Double { (value * 100).rounded() / 100 }
        return LabColor(l: round(color.l), a: round(color.a), b: round(color.b))
    }
}
