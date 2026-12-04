import SwiftUI

/// Neutral chrome, the way grading suites are painted grey: nothing around the picture
/// tints your judgement of it. The only colour in the UI is the temperature ramp.
enum Brand {
    static let graphite = Color(red: 0.118, green: 0.122, blue: 0.133)
    static let slate = Color(red: 0.196, green: 0.2, blue: 0.22)
    static let ash = Color(red: 0.56, green: 0.565, blue: 0.59)
    static let bone = Color(red: 0.925, green: 0.914, blue: 0.886)
    static let amber = Color(red: 1, green: 0.624, blue: 0.18)
    static let sky = Color(red: 0.24, green: 0.608, blue: 1)

    static let green = Color(red: 0.36, green: 0.78, blue: 0.42)
    static let magenta = Color(red: 0.86, green: 0.36, blue: 0.78)
    static let live = Color(red: 0.2, green: 0.82, blue: 0.45)
    static let alert = Color(red: 1, green: 0.42, blue: 0.36)

    /// Cool to warm, matching what the temperature sliders do to the picture.
    static let ramp = LinearGradient(colors: [sky, bone, amber], startPoint: .leading, endPoint: .trailing)
    static let tintRamp = LinearGradient(colors: [green, bone, magenta], startPoint: .leading, endPoint: .trailing)

    static let wordmark = Font.system(size: 19, weight: .semibold).width(.expanded)
    static let heading = Font.system(size: 11, weight: .semibold)
    static let label = Font.system(size: 13)
    static let value = Font.system(size: 12).monospacedDigit()
    static let caption = Font.system(size: 11)
}

/// A thin-track slider. `gradient` paints the whole track; otherwise the track fills
/// from `origin` (the range's lower bound by default) to the knob.
struct TrackSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    var origin: Double?
    var gradient: LinearGradient?
    var enabled = true
    let onChange: (Double) -> Void

    private let knob: CGFloat = 14

    var body: some View {
        GeometryReader { geo in
            let usable = geo.size.width - knob
            let x = usable * fraction(of: value)
            let start = usable * fraction(of: origin ?? range.lowerBound)
            ZStack(alignment: .leading) {
                if let gradient {
                    Capsule().fill(gradient).frame(height: 6)
                } else {
                    Capsule().fill(Brand.slate).frame(height: 4)
                    Capsule().fill(Brand.ash)
                        .frame(width: abs(x - start) + (origin == nil ? knob / 2 : 0), height: 4)
                        .offset(x: origin == nil ? 0 : min(x, start) + knob / 2)
                }
                Circle()
                    .fill(Brand.bone)
                    .overlay(Circle().strokeBorder(Brand.graphite, lineWidth: gradient == nil ? 0 : 2))
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1)
                    .offset(x: x)
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let f = min(max((drag.location.x - knob / 2) / usable, 0), 1)
                onChange(range.lowerBound + f * (range.upperBound - range.lowerBound))
            })
        }
        .frame(height: 18)
        .opacity(enabled ? 1 : 0.3)
        .allowsHitTesting(enabled)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: onChange), in: range)
        }
    }

    private func fraction(of v: Double) -> CGFloat {
        CGFloat((v - range.lowerBound) / (range.upperBound - range.lowerBound))
    }
}

/// Segments for a setting that only comes in a few fixed steps, so it can't be mistaken
/// for something continuous the way a slider would be.
struct StepPicker: View {
    let labels: [String]
    let selected: Int?
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(labels.indices, id: \.self) { i in
                let isOn = i == selected
                Button { onSelect(i) } label: {
                    Text(labels[i])
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isOn ? Brand.graphite : Brand.ash)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 5).fill(isOn ? Brand.bone : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Brand.slate))
    }
}

/// The camera's picture with the part being sent drawn inside it.
/// Drag to move the frame; edges turn amber where it has run out of picture.
struct CropMap: View {
    /// The crop in normalised source coordinates, origin top-left.
    let crop: CGRect
    let sourceAspect: Double
    let onMove: (CGPoint) -> Void

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let frame = CGRect(x: crop.minX * w, y: crop.minY * h, width: crop.width * w, height: crop.height * h)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5).fill(Brand.slate)
                Rectangle()
                    .fill(Brand.bone.opacity(0.14))
                    .overlay(Rectangle().strokeBorder(Brand.bone, lineWidth: 1.5))
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                Path { path in
                    let tolerance = 0.75
                    if frame.minX < tolerance { path.addLines([CGPoint(x: 1, y: frame.minY), CGPoint(x: 1, y: frame.maxY)]) }
                    if frame.maxX > w - tolerance { path.addLines([CGPoint(x: w - 1, y: frame.minY), CGPoint(x: w - 1, y: frame.maxY)]) }
                    if frame.minY < tolerance { path.addLines([CGPoint(x: frame.minX, y: 1), CGPoint(x: frame.maxX, y: 1)]) }
                    if frame.maxY > h - tolerance { path.addLines([CGPoint(x: frame.minX, y: h - 1), CGPoint(x: frame.maxX, y: h - 1)]) }
                }
                .stroke(Brand.amber, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                onMove(CGPoint(x: drag.location.x / w, y: drag.location.y / h))
            })
        }
        .aspectRatio(sourceAspect, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
