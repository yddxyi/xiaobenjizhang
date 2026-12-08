import SwiftUI

/// 账单列表里的一行：分类 emoji（玻璃方块）+ 分类/备注标题 + 时间 + 主题色金额。
struct ExpenseRow: View {

    let record: ExpenseRecord

    /// 有备注时显示「分类 • 备注」，备注超过 5 个字用省略号省略；无备注仅显示分类名
    private var titleText: String {
        let trimmed = record.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return record.categoryTitle
        }
        let displayNote = trimmed.count > 5 ? "\(trimmed.prefix(5))…" : trimmed
        return "\(record.categoryTitle) • \(displayNote)"
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(record.categoryEmoji)
                .font(.title3)
                .frame(width: 46, height: 46)
                // 液态玻璃小方块（和 App 其他玻璃元素同一套视觉规范）
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Design.smallRadius, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(titleText)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(Formatters.time(record.spentAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Text("¥\(record.amount, format: .number.precision(.fractionLength(2)))")
                .font(.body.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Design.accent)
        }
        .padding(.vertical, 3)
    }
}
