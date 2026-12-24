import AtelierCore
import Testing

@testable import AtelierStudio

/// The covering sheet's fields read as people type them (decision 888).
struct CoveringFormTests {
    private func form(_ change: (inout CoveringForm) -> Void) -> CoveringForm {
        var form = CoveringForm(nil)
        change(&form)
        return form
    }

    @Test func formReadsLabAsTypedAndDropsLengthOffNonDrapery() throws {
        let made = try form {
            $0.type = .honeycomb
            $0.mount = .inside
            $0.opacity = .lightFiltering
            $0.material = "  linen  "
            $0.description = "  warm white honeycomb  "
            $0.length = .floor
            $0.l = " 92.5 "
            $0.a = "-0.5"
            $0.b = "4"
        }.covering().get()
        #expect(made.type == .honeycomb)
        #expect(made.mount == .inside)
        #expect(made.opacity == .lightFiltering)
        #expect(made.material == "linen")
        #expect(made.description == "warm white honeycomb")
        #expect(made.length == nil)
        #expect(made.color == LabColor(l: 92.5, a: -0.5, b: 4))
        #expect(made.source == .lab)
    }

    @Test func draperyKeepsLength() throws {
        let made = try form {
            $0.type = .drapery
            $0.mount = .outside
            $0.length = .floor
        }.covering().get()
        #expect(made.type == .drapery)
        #expect(made.length == .floor)
    }

    @Test func formRefusesInvalidColorAndOverlongTexts() {
        let comma = form {
            $0.l = "52,3"
            $0.a = "0"
            $0.b = "0"
        }.covering()
        #expect(comma == .failure(.color(.notANumber(field: "L*"))))
        #expect(CoveringFormError.color(.notANumber(field: "L*")).description.contains("period"))

        let partial = form {
            $0.l = "50"
            $0.b = " "
        }.covering()
        #expect(partial == .failure(.color(.labIncomplete)))
        #expect(
            CoveringFormError.color(.labIncomplete).description
                == "Fill in L*, a* and b*, or leave all three empty for the type's usual color.")

        let badHex = form {
            $0.entry = .hex
            $0.hex = "#FFF"
        }.covering()
        #expect(badHex == .failure(.color(.hexNotSixDigits)))

        let noPhoto = form { $0.entry = .photo }.covering()
        #expect(noPhoto == .failure(.color(.noPhotoSample)))

        let longMaterial = form {
            $0.material = String(repeating: "x", count: WindowCovering.maximumMaterialLength + 1)
        }.covering()
        #expect(longMaterial == .failure(.materialTooLong))

        let longDescription = form {
            $0.description = String(repeating: "x", count: WindowCovering.maximumDescriptionLength + 1)
        }.covering()
        #expect(longDescription == .failure(.descriptionTooLong))
    }

    @Test func formReadsHexAndPhotoAndEmptyLabUsesDefaultColor() throws {
        let hexMade = try form {
            $0.type = .roman
            $0.entry = .hex
            $0.hex = " #f2efe6 "
        }.covering().get()
        #expect(hexMade.source == .hex)
        #expect(hexMade.color == LabColor(srgbHex: "F2EFE6"))

        let photoMade = try form {
            $0.entry = .photo
            $0.sampled = LabColor(l: 80, a: 2, b: 9)
        }.covering().get()
        #expect(photoMade.source == .photo)
        #expect(photoMade.color == LabColor(l: 80, a: 2, b: 9))

        let emptyLab = try form { $0.type = .woodBlind }.covering().get()
        #expect(emptyLab.color == nil && emptyLab.source == .lab)
        #expect(emptyLab.shownColor == CoveringType.woodBlind.defaultColor)
    }

    @Test func noneTypeReturnsBareNoneCovering() throws {
        let made = try form {
            $0.type = .none
            $0.mount = .inside
            $0.material = "linen"
            $0.l = "90"
            $0.a = "0"
            $0.b = "4"
            $0.product = CoveringProduct(catalogID: "c", entryID: "e", name: "N")
        }.covering().get()
        #expect(made == WindowCovering(type: .none, source: .lab))
    }

    @Test func designerAndImportedCoveringsKeepSourceOnlyWhenUnchanged() throws {
        let imported = WindowCovering(
            type: .woodBlind,
            mount: .inside,
            opacity: .roomDarkening,
            material: "oak",
            color: LabColor(l: 60, a: 7, b: 25),
            source: .imported(from: .houseProject, value: "wood"))
        #expect(try CoveringForm(imported).covering().get() == imported)

        var edited = CoveringForm(imported)
        edited.material = "basswood"
        let changed = try edited.covering().get()
        #expect(changed.source == .lab && changed.material == "basswood")

        let designer = WindowCovering(
            type: .drapery,
            mount: .outside,
            material: "linen",
            length: .floor,
            source: .designer)
        #expect(try CoveringForm(designer).covering().get() == designer)

        var editedDesigner = CoveringForm(designer)
        editedDesigner.material = "cotton"
        let changedDesigner = try editedDesigner.covering().get()
        #expect(changedDesigner.source == .lab && changedDesigner.material == "cotton")
    }

    /// A Nix reading is not offered under a color the designer suggested, until another is entered (decision 1504).
    @Test func aDesignersCoveringSaysItsColorWasNotMeasured() {
        let suggested = WindowCovering(
            type: .drapery, material: "linen", color: LabColor(l: 91, a: 1, b: 6), source: .designer)
        var form = CoveringForm(suggested)
        #expect(FinishText.labNote(for: form) == FinishText.designerNote)
        form.material = "cotton"
        #expect(FinishText.labNote(for: form) == FinishText.designerNote)
        form.l = "80"
        #expect(FinishText.labNote(for: form) == FinishText.labNote)
        form = CoveringForm(suggested)
        form.entry = .hex
        #expect(!form.isDesigners)
        // Nothing to call suggested: a covering with no color, a person's and a new one.
        var plain = suggested
        plain.color = nil
        var typed = suggested
        typed.source = .lab
        for covering in [plain, typed, nil] {
            #expect(FinishText.labNote(for: CoveringForm(covering)) == FinishText.labNote)
        }
    }

    @Test func reopeningCoveringRoundTrips() throws {
        let full = WindowCovering(
            type: .drapery,
            mount: .outside,
            opacity: .lightFiltering,
            material: "linen",
            color: LabColor(l: 91, a: 1, b: 6),
            description: "warm white linen drapery",
            length: .floor,
            product: CoveringProduct(
                catalogID: "made-up", entryID: "dr-linen-lf", name: "Example Drapery Belgian Linen"),
            source: .lab)
        #expect(try CoveringForm(full).covering().get() == full)

        let hex = try form {
            $0.entry = .hex
            $0.hex = "#F2EFE6"
        }.covering().get()
        let reopened = CoveringForm(hex)
        #expect(reopened.entry == .hex && reopened.hex == "#F2EFE6")
        #expect(try reopened.covering().get() == hex)
    }
}

/// The covering sheet's two layers: a covering and a drapery over it (decision 903).
struct LayeredCoveringFormTests {
    private let roman = WindowCovering(
        type: .roman, mount: .inside, material: "linen", color: LabColor(l: 88, a: 1, b: 8), source: .lab)
    private let drapery = WindowCovering(
        type: .drapery, mount: .outside, opacity: .lightFiltering, material: "linen",
        color: LabColor(l: 91, a: 1, b: 6), description: "warm white linen drapery, floor length", length: .floor,
        source: .lab)

    @Test func bothLayersRoundTripThroughTheForm() throws {
        let form = LayeredCoveringForm(covering: roman, over: drapery)
        #expect(form.hasOver)
        let layers = try form.layers().get()
        #expect(layers.covering == roman)
        #expect(layers.over == drapery)
    }

    @Test func theCheckboxOffRemovesTheDrapery() throws {
        var form = LayeredCoveringForm(covering: roman, over: drapery)
        form.hasOver = false
        #expect(try form.layers().get().over == nil)
        form.hasOver = true
        #expect(form.over?.type == .drapery)
        #expect(try form.layers().get().over?.type == .drapery)
    }

    @Test func aNoneBaseTakesNoDrapery() throws {
        var form = LayeredCoveringForm(covering: roman, over: drapery)
        #expect(form.canLayer)
        form.base.type = .none
        #expect(!form.canLayer)
        let layers = try form.layers().get()
        #expect(layers.covering.type == .none)
        #expect(layers.over == nil)
    }

    @Test func theDraperyIsAlwaysADraperyAndAProblemWithItIsReported() throws {
        var form = LayeredCoveringForm(covering: roman)
        form.hasOver = true
        form.over?.type = .roller
        #expect(try form.layers().get().over?.type == .drapery)
        form.over?.l = "52,3"
        form.over?.a = "0"
        form.over?.b = "0"
        #expect(throws: CoveringFormError.self) { try form.layers().get() }
    }

    @Test func anEditedDesignerDraperyTakesLabAndAnUntouchedOneKeepsItsSource() throws {
        var designer = drapery
        designer.source = .designer
        var form = LayeredCoveringForm(covering: roman, over: designer)
        #expect(try form.layers().get().over?.source == .designer)
        form.over?.material = "wool"
        let edited = try #require(try form.layers().get().over)
        #expect(edited.material == "wool")
        #expect(edited.source == .lab)
    }
}
