import SwiftUI

/// 记账与账单详情共用的四行表单：消费金额、消费时间、分类、备注（左文字、右输入）
struct ExpenseFormFields: View {

    @Binding var amountText: String
    @Binding var spentAt: Date
    @Binding var category: ExpenseCategory
    @Binding var note: String

    var body: some View {
        HStack {
            Text("消费金额")
            Spacer(minLength: 16)
            HStack(spacing: 4) {
                Text("¥")
                    .foregroundStyle(.secondary)
                TextField("0.00", text: $amountText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .fontWeight(.semibold)
                    .foregroundStyle(Design.accent)
            }
            .frame(maxWidth: 180, alignment: .trailing)
        }

        DatePicker("消费时间", selection: $spentAt)

        Picker("分类", selection: $category) {
            ForEach(ExpenseCategory.allCases) { item in
                Text("\(item.emoji) \(item.title)").tag(item)
            }
        }
        .pickerStyle(.menu)

        HStack {
            Text("备注")
            Spacer(minLength: 16)
            TextField("", text: $note)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}
