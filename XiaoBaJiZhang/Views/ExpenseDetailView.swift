import SwiftUI
import SwiftData
import os

/// 账单详情页：修改消费金额 / 消费时间 / 分类 / 备注，以及删除记录
///
/// 采用本地草稿态编辑，只有点「完成」且金额合法时才写回数据库，
/// 避免直接改写 SwiftData 模型导致返回后留下半成品或非法金额。
struct ExpenseDetailView: View {

    let record: ExpenseRecord

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var amountText: String
    @State private var category: ExpenseCategory
    @State private var spentAt: Date
    @State private var note: String

    @State private var showDeleteConfirm = false
    @State private var saveError: String?

    private let initialCategory: ExpenseCategory
    private let hasBuiltInCategory: Bool

    private static let logger = Logger(subsystem: "com.xiaobajizhang.app", category: "detail")

    init(record: ExpenseRecord) {
        self.record = record
        let builtIn = ExpenseCategory(rawValue: record.categoryRaw)
        self.hasBuiltInCategory = (builtIn != nil)
        self.initialCategory = builtIn ?? .other
        _amountText = State(initialValue: String(format: "%.2f", record.amount))
        _category = State(initialValue: builtIn ?? .other)
        _spentAt = State(initialValue: record.spentAt)
        _note = State(initialValue: record.note)
    }

    private var validAmount: Double? {
        let cleaned = AddExpenseViewModel.sanitizeAmountText(amountText)
        guard let value = Double(cleaned), ExpenseRecord.isValidAmount(value) else { return nil }
        return value
    }

    var body: some View {
        Form {
            Section {
                ExpenseFormFields(
                    amountText: $amountText,
                    spentAt: $spentAt,
                    category: $category,
                    note: $note
                )
            }

            Section {
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Label("删除这条记录", systemImage: "trash")
                }
            }
        }
        .navigationTitle("账单详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("完成") { saveAndClose() }
                    .disabled(validAmount == nil)
            }
        }
        .confirmationDialog("确定删除吗？删除后无法恢复。", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除", role: .destructive) { deleteRecord() }
            Button("取消", role: .cancel) {}
        }
        .alert("出错了", isPresented: Binding(
            get: { saveError != nil },
            set: { _ in saveError = nil }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
    }

    // MARK: - 操作

    private func saveAndClose() {
        guard let amount = validAmount else {
            saveError = "请输入正确的金额，例如 25.5"
            return
        }
        record.amount = amount
        if hasBuiltInCategory || category != initialCategory {
            record.category = category
        }
        record.spentAt = spentAt
        record.note = note.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            try modelContext.save()
            dismiss()
        } catch {
            Self.logger.error("保存账单失败: \(error.localizedDescription, privacy: .public)")
            saveError = "保存失败：\(error.localizedDescription)"
        }
    }

    private func deleteRecord() {
        modelContext.delete(record)
        do {
            try modelContext.save()
            dismiss()
        } catch {
            Self.logger.error("删除账单失败: \(error.localizedDescription, privacy: .public)")
            saveError = "删除失败：\(error.localizedDescription)"
        }
    }
}
