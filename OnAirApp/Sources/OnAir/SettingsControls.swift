import SwiftUI

/// A number next to the stepper that changes it (Apple's HIG: a stepper doesn't show its own
/// value, so put it next to a field that does). The label stays still; the value is a real text
/// field, and Return or leaving the field checks it against the allowed range.
struct NumberSetting: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    var unit: (Int) -> String = { _ in "" }
    var format: (Int) -> String = { "\($0)" }
    var width: CGFloat = 52

    var body: some View {
        LabeledContent(title) {
            NumberValueControl(title: title, value: $value, range: range, step: step,
                               unit: unit, format: format, parse: parse, width: width)
        }
    }

    var parse: (String) -> Int? = { Int($0.trimmingCharacters(in: .whitespaces)) }
}

/// The value field and stepper, for rows that already have their own label (volume rows).
struct NumberValueControl: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    var unit: (Int) -> String = { _ in "" }
    var format: (Int) -> String = { "\($0)" }
    var parse: (String) -> Int? = { Int($0.trimmingCharacters(in: .whitespaces)) }
    var width: CGFloat = 52
    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField(title, text: $text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: width)
                .focused($editing)
                .onAppear { text = format(value) }
                .onChange(of: value) { _, new in if !editing { text = format(new) } }
                .onChange(of: editing) { _, now in if !now { commit() } }
                .onSubmit { commit() }
                .accessibilityLabel(title)
            let words = unit(value)
            if !words.isEmpty { Text(words).foregroundStyle(.secondary) }
            Stepper(title, value: Binding(get: { value }, set: { value = clamped($0) }),
                    in: range, step: step)
                .labelsHidden()
                .accessibilityLabel("Adjust \(title)")
        }
    }

    private func commit() {
        let entered = parse(text)
        guard let entered else { text = format(value); return }
        value = clamped(entered)
        text = format(value)
    }

    /// Inside the range, and on the stepper's increment when it has one.
    private func clamped(_ n: Int) -> Int {
        let bounded = min(max(n, range.lowerBound), range.upperBound)
        guard step > 1 else { return bounded }
        let steps = (bounded - range.lowerBound) / step
        return range.lowerBound + steps * step
    }
}

/// A volume from 5 to 100 in steps of 5: a slider for the shape of it, and the exact number
/// with its percent sign and stepper, as the HIG suggests for sliders.
struct VolumeSlider: View {
    @Binding var value: Int
    let label: String
    /// A Grid cell only offers a slider its narrow ideal width, so it gets one here.
    var width: CGFloat = 70

    var body: some View {
        HStack(spacing: 4) {
            Slider(value: Binding(get: { Double(value) }, set: { value = Int(($0 / 5).rounded()) * 5 }), in: 5...100)
                .controlSize(.small)
                .labelsHidden()
                .frame(width: width)
                .accessibilityLabel(label)
            NumberValueControl(title: label, value: $value, range: 5...100, step: 5,
                               unit: { _ in "%" }, width: 36)
        }
    }
}
