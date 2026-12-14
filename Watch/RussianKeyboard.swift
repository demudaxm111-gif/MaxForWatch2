import SwiftUI

struct RussianKeyboard: View {
    @Binding var draft: String
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var numbers = false
    @State private var shift = false

    private let letters = ["абвг", "деёж", "зийк", "лмно", "прст", "уфхц", "чшщъ", "ыьэю", "я.,?"]
    private let symbols = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "!?…:", "-()!"]

    private func append(_ value: String) {
        guard draft.count < 2000 else { return }
        draft.append(contentsOf: value)
        selected = nil
        if let last = value.last {
            if last.isLetter { shift = false }
            if ".!?…".contains(last) { shift = true }
        }
    }

    private func key(_ label: String, icon: String? = nil, active: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let icon {
                    Image(systemName: icon)
                } else {
                    Text(verbatim: label).lineLimit(1).minimumScaleFactor(0.65)
                }
            }
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(active ? Color.teal : Color(white: 0.19), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func groupKey(_ group: String) -> some View {
        let label = shift && !numbers ? group.uppercased() : group
        return key(label) {
            if label.count == 1 { append(label) }
            else { selected = label }
        }
    }

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Text(verbatim: draft.isEmpty ? "Вопрос" : draft + "│")
                    .foregroundStyle(draft.isEmpty ? Color.secondary : Color.white)
                    .lineLimit(1).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                key("Готово", icon: "checkmark", active: true) { dismiss() }
                    .frame(width: 36)
            }
            .frame(height: 27)
            if let selected {
                let characters = selected.map { String($0) }
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 3) {
                        ForEach(0..<2, id: \.self) { col in
                            let symbol = characters[row * 2 + col]
                            key(symbol) { append(symbol) }
                        }
                    }
                }
                key("Назад", icon: "arrow.uturn.backward") { self.selected = nil }
                    .frame(height: 25)
            } else {
                let groups = numbers ? symbols : letters
                let columns = numbers ? 4 : 3
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 3) {
                        ForEach(0..<columns, id: \.self) { col in
                            groupKey(groups[row * columns + col])
                        }
                    }
                }
            }
            HStack(spacing: 3) {
                key(numbers ? "АБВ" : "123") { numbers.toggle(); selected = nil }
                if !numbers {
                    key("Регистр", icon: shift ? "shift.fill" : "shift", active: shift) {
                        shift.toggle()
                        if let group = selected {
                            selected = shift ? group.uppercased() : group.lowercased()
                        }
                    }
                }
                key("Пробел", icon: "space") { append(" ") }
                key("Удалить", icon: "delete.left") {
                    selected = nil
                    if !draft.isEmpty { draft.removeLast() }
                    shift = draft.isEmpty
                }
            }
            .frame(height: 30)
        }
        .navigationTitle("Русский")
        .onAppear { shift = draft.isEmpty || draft.hasSuffix(". ") || draft.hasSuffix("! ") || draft.hasSuffix("? ") }
    }
}

