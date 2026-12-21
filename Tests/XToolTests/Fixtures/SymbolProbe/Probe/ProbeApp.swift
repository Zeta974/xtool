import SwiftUI

@main
struct SymbolProbeApp: App {
    var body: some Scene {
        WindowGroup {
            ProbeView()
        }
    }
}

private let names = ["RingRegular", "RingScales", "RingAll", "ArrowVariable", "LayersVariable", "LayersMotion",
                     "StretchVariable", "Commands", "Elements", "LayersStatic", "IntentTemplate", "IntentHierarchical",
                     "IntentMulticolor", "VariableValue", "Directions", "ShapeRect", "ShapeEllipse", "ShapePolygon",
                     "ShapeGroup", "ShapeCurve", "CornersWireframe", "CornersPlain"]
private let weights: [Font.Weight] = [.ultraLight, .regular, .semibold, .black]

struct ProbeView: View {
    var body: some View {
        NavigationStack {
            List(names, id: \.self) { name in
                VStack(alignment: .leading) {
                    Text(name).font(.caption)
                    HStack {
                        ForEach(weights.indices, id: \.self) { index in
                            Image(name).font(.system(size: 28, weight: weights[index]))
                        }
                    }
                    HStack {
                        Image(name).imageScale(.small)
                        Image(name).imageScale(.medium)
                        Image(name).imageScale(.large)
                        Image(name).symbolRenderingMode(.hierarchical).foregroundStyle(.purple)
                        Image(name).symbolRenderingMode(.multicolor)
                        Image(name).symbolRenderingMode(.palette).foregroundStyle(.red, .green, .blue)
                    }
                    .font(.system(size: 28))
                }
            }
            .navigationTitle("SymbolProbe")
        }
    }
}
