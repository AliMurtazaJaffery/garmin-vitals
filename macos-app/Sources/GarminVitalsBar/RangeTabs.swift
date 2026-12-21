// RangeTabs.swift
// Compact stock/crypto-style selector tabs: a row of simple text tabs where the
// active option is highlighted in green. Used only inside the section that
// actually consumes the selection (Trends, Averages card, AI context window,
// activity types). `RangeTabs` is the Int-day preset wrapper around ChoiceTabs.

import SwiftUI

struct ChoiceTabs<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    init(
        selection: Binding<Value>,
        options: [Value],
        label: @escaping (Value) -> String
    ) {
        self._selection = selection
        self.options = options
        self.label = label
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let active = selection == option
                Button {
                    guard !active else { return }
                    selection = option
                } label: {
                    Text(label(option))
                        .font(.system(size: 11, weight: active ? .bold : .medium))
                        .foregroundStyle(active ? Color.gvGreen : Color.gvMuted)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(active ? Color.gvGreen.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show \(label(option))")
                .accessibilityLabel("Show \(label(option))")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }
}

struct RangeTabs: View {
    @Binding var selection: Int
    let options: [Int]
    let label: (Int) -> String

    init(
        selection: Binding<Int>,
        options: [Int],
        label: @escaping (Int) -> String = { range in
            switch range {
            case 3650: return "All"
            case 365: return "1Y"
            case 180: return "6M"
            default: return "\(range)D"
            }
        }
    ) {
        self._selection = selection
        self.options = options
        self.label = label
    }

    var body: some View {
        ChoiceTabs(selection: $selection, options: options, label: label)
    }
}
