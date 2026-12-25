import AtelierCore
import Testing

@testable import AtelierStudio

/// The finish sheet's fields read as people type them (decision 766).
struct FinishFormTests {
    private func form(_ change: (inout FinishForm) -> Void) -> FinishForm {
        var form = FinishForm(nil)
        change(&form)
        return form
    }

    @Test func formReadsLabAsTyped() throws {
        let made = try form {
            $0.l = " 52.3 "
            $0.a = "-1.5"
            $0.b = "20"
        }.finish().get()
        #expect(made.color == LabColor(l: 52.3, a: -1.5, b: 20))
        #expect(made.source == .lab && made.kind == .paint)
    }

    @Test func formRefusesACommaDecimal() {
        let result = form {
            $0.l = "52,3"
            $0.a = "0"
            $0.b = "0"
        }.finish()
        #expect(result == .failure(.notANumber(field: "L*")))
        #expect(FinishFormError.notANumber(field: "L*").description.contains("period"))
    }

    @Test func formReadsHexInEveryCase() throws {
        let colors = try ["#f2efe6", "F2EFE6", " #F2EFE6 "].map { text in
            try form {
                $0.entry = .hex
                $0.hex = text
            }.finish().get()
        }
        #expect(colors.allSatisfy { $0 == colors[0] && $0.source == .hex })
        #expect(colors[0].color == LabColor(srgbHex: "F2EFE6"))
        for bad in ["#FFF", "#F2EFE", "#F2EFEG", "+F2EFE6", ""] {
            let result = form {
                $0.entry = .hex
                $0.hex = bad
            }.finish()
            #expect(result == .failure(.hexNotSixDigits), "\(bad)")
        }
        #expect(FinishFormError.hexNotSixDigits.description == "Six hex digits, like #F2EFE6.")
    }

    @Test func formWithEmptyLabHasNoColor() throws {
        let made = try form { $0.kind = .wood }.finish().get()
        #expect(made == SurfaceFinish(kind: .wood, source: .lab))
        #expect(made.shownColor == SurfaceKind.wood.defaultColor)
        let partial = form {
            $0.l = "50"
            $0.b = " "
        }
        #expect(partial.finish() == .failure(.labIncomplete))
        let dark = form {
            $0.l = "101"
            $0.a = "0"
            $0.b = "0"
        }
        #expect(dark.finish() == .failure(.lightnessOutOfRange))
    }

    @Test func formNeedsASampleForPhoto() throws {
        var photo = form { $0.entry = .photo }
        #expect(photo.finish() == .failure(.noPhotoSample))
        photo.sampled = LabColor(l: 80, a: 2, b: 9)
        let made = try photo.finish().get()
        #expect(made.color == LabColor(l: 80, a: 2, b: 9) && made.source == .photo)
    }

    @Test func anImportedFinishKeepsItsSource() throws {
        let imported = SurfaceFinish(
            kind: .wood, color: LabColor(l: 60, a: 7, b: 25), name: "Oak",
            source: .imported(from: .magicPlan, value: "Hardwood"))
        #expect(try FinishForm(imported).finish().get() == imported)
        var changed = FinishForm(imported)
        changed.name = "White oak"
        let made = try changed.finish().get()
        #expect(made.source == .lab && made.name == "White oak" && made.color == imported.color)
    }

    /// A designer's finish stays its suggestion while its color is the one it suggested, since that was never measured,
    /// and another color makes it the person's (decision 1271, amended by 1545).
    @Test func aDesignerFinishIsThePersonsOnceItsColorChanges() throws {
        let suggested = SurfaceFinish(
            kind: .paint, color: LabColor(srgbHex: "#2F4A3C"), name: "Deep sage", source: .designer)
        #expect(try FinishForm(suggested).finish().get() == suggested)
        let plain = SurfaceFinish(kind: .wood, source: .designer)
        #expect(try FinishForm(plain).finish().get() == plain)
        // Its other words are the person's to change, and the change is kept.
        var renamed = FinishForm(suggested)
        renamed.name = "Our sage"
        renamed.kind = .other
        renamed.lrv = "6"
        #expect(
            try renamed.finish().get()
                == SurfaceFinish(
                    kind: .other, color: suggested.color, lrv: 6, name: "Our sage", source: .designer))
        #expect(renamed.isDesigners)
        // An LRV not finished being typed does not make the color a reading.
        renamed.lrv = "6."
        renamed.lrv += "x"
        #expect(renamed.finish() == .failure(.notANumber(field: "LRV")) && renamed.isDesigners)

        func source(_ change: (inout FinishForm) -> Void) throws -> FinishSource {
            var form = FinishForm(suggested)
            change(&form)
            return try form.finish().get().source
        }
        #expect(try source { $0.name = "Our sage" } == .designer)
        #expect(try source { $0.name = "" } == .designer)
        #expect(try source { $0.kind = .other } == .designer)
        #expect(try source { $0.lrv = "6" } == .designer)
        #expect(try source { $0.l = "30" } == .lab)
        #expect(
            try source {
                $0.l = ""
                $0.a = ""
                $0.b = ""
            } == .lab)
        #expect(try source { $0.image = Self.image } == .designer)
        // The same color typed as hex is the person's entry.
        let retyped: (inout FinishForm) -> Void = {
            $0.entry = .hex
            $0.hex = "#2F4A3C"
        }
        #expect(try source(retyped) == .hex)
        #expect(
            try source {
                $0.entry = .photo
                $0.sampled = suggested.color
            } == .photo)
        // Changed and changed back is unchanged.
        #expect(
            try source {
                let l = $0.l
                $0.l = "30"
                $0.l = l
            } == .designer)
    }

    /// An image laid over a suggested color measures nothing, so the color is still the designer's with it, and once it
    /// is taken off again after a save (decision 1545).
    @Test func anImageAddedAndRemovedLeavesTheDesignersMark() throws {
        let suggested = SurfaceFinish(kind: .paint, color: LabColor(srgbHex: "#2F4A3C"), source: .designer)
        var form = FinishForm(suggested)
        form.image = Self.image
        let saved = try form.finish().get()
        #expect(saved.source == .designer && saved.image == Self.image)
        var reopened = FinishForm(saved)
        #expect(FinishText.labNote(for: reopened) == FinishText.designerNote)
        reopened.image = nil
        #expect(try reopened.finish().get() == suggested)
        // With no color there is nothing suggested left but the kind, so the image is the person's finish.
        var plain = FinishForm(SurfaceFinish(kind: .wood, source: .designer))
        plain.image = Self.image
        #expect(try plain.finish().get().source == .image)
    }

    @Test func aFormOpenedOverAFinishGivesItBack() throws {
        let finishes = [
            SurfaceFinish(kind: .tile, color: LabColor(l: 82.5, a: -0.5, b: 2), lrv: 61.5, name: "Gray", source: .lab),
            SurfaceFinish(kind: .paint, source: .lab),
            SurfaceFinish(kind: .carpet, color: LabColor(l: 70, a: 3, b: 12), source: .photo),
        ]
        for finish in finishes {
            #expect(try FinishForm(finish).finish().get() == finish)
        }
        let hex = try form {
            $0.entry = .hex
            $0.hex = "#F2EFE6"
        }.finish().get()
        let reopened = FinishForm(hex)
        #expect(reopened.entry == .hex && reopened.hex == "#F2EFE6")
        #expect(try reopened.finish().get() == hex)
    }

    @Test func lrvAndNameAreChecked() {
        #expect(form { $0.lrv = "101" }.finish() == .failure(.lrvOutOfRange))
        #expect(form { $0.lrv = "7,5" }.finish() == .failure(.notANumber(field: "LRV")))
        #expect(form { $0.name = String(repeating: "x", count: 101) }.finish() == .failure(.nameTooLong))
        #expect((try? form { $0.name = "  " }.finish().get())?.name == nil)
    }

    // MARK: An image (decision 826)

    private static let image = SurfaceImage(digest: String(repeating: "c4", count: 32), fileExtension: .png)

    @Test func anImageWithNoColorHasSourceImage() throws {
        let finish = try form { $0.image = Self.image }.finish().get()
        #expect(finish.source == .image)
        #expect(finish.color == nil)
        #expect(finish.image == Self.image)
    }

    @Test func anImageWithAColorKeepsItsEntry() throws {
        let finish = try form {
            $0.image = Self.image
            $0.entry = .hex
            $0.hex = "#336699"
        }.finish().get()
        #expect(finish.source == .hex)
        #expect(finish.color != nil)
        #expect(finish.image == Self.image)
        let lab = try form {
            $0.image = Self.image
            $0.l = "50"
            $0.a = "0"
            $0.b = "0"
        }.finish().get()
        #expect(lab.source == .lab && lab.color == LabColor(l: 50, a: 0, b: 0) && lab.image == Self.image)
    }

    @Test func removingTheImageOfAnImageOnlyFinish() throws {
        var form = FinishForm(SurfaceFinish(kind: .paint, source: .image, image: Self.image))
        form.image = nil
        let finish = try form.finish().get()
        #expect(finish.source == .lab)
        #expect(finish.color == nil)
        #expect(finish.image == nil)
    }

    @Test func aFinishOpensWithItsImage() throws {
        let original = SurfaceFinish(
            kind: .tile, color: LabColor(l: 70, a: 1, b: 2), source: .lab, image: Self.image.turned())
        let form = FinishForm(original)
        #expect(form.image == Self.image.turned())
        #expect(try form.finish().get() == original)
        let imageOnly = SurfaceFinish(kind: .paint, source: .image, image: Self.image)
        #expect(try FinishForm(imageOnly).finish().get() == imageOnly)
    }

    /// MagicPlan gives a floor's kind and no color: saved unchanged it is still MagicPlan's, and a color is only ever the
    /// one a person gives (decision 1387).
    @Test func anImportedFloorTypeGainsNoColor() throws {
        for word in ["Hardwood", "Made-up Cork"] {
            let imported = MagicPlanFloorTypes.finish(for: word)
            #expect(imported.color == nil)
            #expect(try FinishForm(imported).finish().get() == imported)
            var form = FinishForm(imported)
            form.l = "45"
            form.a = "9"
            form.b = "20"
            let made = try form.finish().get()
            #expect(made.source == .lab && made.color == LabColor(l: 45, a: 9, b: 20))
            #expect(made.kind == imported.kind && made.name == imported.name)
            form = FinishForm(imported)
            form.lrv = "30"
            #expect(try form.finish().get().color == nil)
        }
    }
}
