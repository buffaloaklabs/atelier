import AtelierPhoneKit
import SwiftUI

/// The open room: its plan or its 3D view, and which of its layouts is shown.
struct RoomView: View {
    let model: PhoneModel

    var body: some View {
        Group {
            if let open = model.open {
                switch model.look {
                case .plan: PlanPane(open: open, pictures: model.pictures)
                case .room3D: Room3DPane(model: model)
                }
            } else if let problem = model.roomProblem {
                ContentUnavailableView(
                    "This Room Can’t Be Shown", systemImage: "exclamationmark.triangle", description: Text(problem))
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            if let open = model.open, let problem = model.layoutProblem {
                // Clear of the 3D view's info button, at the top right.
                LayoutProblem(
                    words: problem, shown: model.awaitsAnotherLayout ? open.layoutName(open.variant) : nil
                ) {
                    model.select(variant: open.variant)
                }
                .padding(.horizontal, 60)
                .padding(.top, 8)
            }
        }
        .navigationTitle(model.open?.name ?? "")
        .navigationSubtitle(model.open.map { $0.layoutName($0.variant) } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let open = model.open, open.variants.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Layout", systemImage: "square.on.square") {
                        Picker(
                            "Layout", selection: Binding(get: { open.variant }, set: { model.select(variant: $0) })
                        ) {
                            ForEach(open.variants, id: \.self) { name in
                                Text(
                                    name == open.activeVariant
                                        ? "\(open.layoutName(name)) (open on the Mac)" : open.layoutName(name)
                                ).tag(name)
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Picker("View", selection: Binding(get: { model.look }, set: { model.show($0) })) {
                ForEach(PhoneModel.Look.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Show the Room As")
            .frame(maxWidth: 260)
            .padding(.vertical, 8)
        }
    }
}

/// Why the layout chosen is not the one shown, and a way to stay with the one that is (decision 1627); or, with no
/// layout to stay on, why the one shown is out of date (decision 1987).
private struct LayoutProblem: View {
    let words: String
    let shown: String?
    let stay: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            Text(words).font(.callout).multilineTextAlignment(.center).lineLimit(5)
            if let shown { Button("Stay on \(shown)", action: stay).font(.callout) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .rect(cornerRadius: 20))
    }
}

private struct PlanPane: View {
    let open: OpenRoom
    let pictures: Set<URL>
    @State private var zoom = PlanZoom()

    var body: some View {
        GeometryReader { geometry in
            PlanView(open, zoom: zoom, pictures: pictures)
                .reachable(
                    zoom: { zoom.step(closer: $0, in: geometry.size) }, fit: { zoom = PlanZoom() }
                )
                .accessibilityScrollAction { edge in
                    let half = CGSize(width: geometry.size.width / 2, height: geometry.size.height / 2)
                    switch edge {
                    case .leading: zoom.move(x: half.width, y: 0, in: geometry.size)
                    case .trailing: zoom.move(x: -half.width, y: 0, in: geometry.size)
                    case .top: zoom.move(x: 0, y: half.height, in: geometry.size)
                    case .bottom: zoom.move(x: 0, y: -half.height, in: geometry.size)
                    }
                }
                .overlay {
                    TouchSurface { touch in
                        switch touch {
                        case .drag(let by), .twoFingerDrag(let by): zoom.move(x: by.x, y: by.y, in: geometry.size)
                        case .pinch(let scale, let center): zoom.zoom(by: scale, about: center, in: geometry.size)
                        case .doubleTap: zoom = PlanZoom()
                        }
                    }
                }
                .onChange(of: geometry.size) { zoom.fit(in: geometry.size) }
        }
    }
}
