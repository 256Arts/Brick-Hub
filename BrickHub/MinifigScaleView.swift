import BrickWorkspace
import SwiftUI

struct MinifigScaleView: View {
    @State private var scale = MinifigScale()
    @FocusState private var editing: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                ScaleMenu(ratio: $scale.ratio)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        RealObjectFields(scale: $scale)
                        BrickModelFields(scale: $scale)
                    }
                    VStack(spacing: 24) {
                        RealObjectFields(scale: $scale)
                        BrickModelFields(scale: $scale)
                    }
                }
                .focused($editing)
                .numberEntry()
                .textFieldStyle(.roundedBorder)
            }
            .frame(idealWidth: 500, maxWidth: 500)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Minifigure Scale Calculator")
        #if !os(visionOS)   // its keyboard has a Hide key
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done", systemImage: "checkmark") { editing = false }
            }
        }
        #endif
    }
}

private struct ScaleMenu: View {
    @Binding var ratio: Double

    var body: some View {
        Menu {
            ForEach(MinifigScale.Preset.allCases, id: \.self) { preset in
                Button(preset.title) { ratio = preset.rawValue }
            }
        } label: {
            VStack {
                Text("\(ratio, format: .number.precision(.fractionLength(0...2))) : 1")
                    .font(.headline)
                    .accessibilityLabel("\(ratio, format: .number.precision(.fractionLength(0...2))) to 1")
                if let preset = MinifigScale.Preset(rawValue: ratio) {
                    Text(preset.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.glass)
        .controlSize(.extraLarge)
    }
}

private extension MinifigScale.Preset {
    var title: LocalizedStringResource {
        switch self {
        case .trophyFig: "Trophy Fig Scale"
        case .small: "Minifig Scale (Small)"
        case .minifig: "Minifig Scale"
        case .large: "Minifig Scale (Large)"
        }
    }
}

private struct RealObjectFields: View {
    @Binding var scale: MinifigScale

    var body: some View {
        VStack {
            Text("Real Object").font(.headline)
            ScaleField(title: "Meters", value: $scale.meters)
            ScaleField(title: "Feet", value: $scale.feet)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct BrickModelFields: View {
    @Binding var scale: MinifigScale

    var body: some View {
        VStack {
            Text("Brick Model").font(.headline)
            ScaleField(title: "Studs", value: $scale.studs)
            ScaleField(title: "Stacked Bricks", value: $scale.stackedBricks)
            ScaleField(title: "Centimeters", value: $scale.centimeters)
            ScaleField(title: "Inches", value: $scale.inches)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct ScaleField: View {
    let title: LocalizedStringKey
    @Binding var value: Double

    var body: some View {
        LabeledContent(title) {
            TextField(title, value: $value, format: .number.precision(.fractionLength(0...1)))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 80, idealWidth: 110, maxWidth: 150)
        }
    }
}
