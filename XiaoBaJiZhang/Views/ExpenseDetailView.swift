import SwiftUI
import SwiftData
import os

/// 账单详情页：查看大图、修改金额/分类/时间/备注、删除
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
    @State private var showZoom = false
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
            // 消费截图（有缩略图才显示这一区块）
            if let data = record.thumbnail, let image = UIImage(data: data) {
                Section("消费截图") {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 200)
                        .clipShape(RoundedRectangle(cornerRadius: Design.smallRadius, style: .continuous))
                        .onTapGesture { showZoom = true }
                }
            }

            Section("金额") {
                HStack(spacing: 4) {
                    Text("¥")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("0.00", text: $amountText)
                        .keyboardType(.decimalPad)
                        .font(.title3.weight(.bold))
                }
            }

            Section("分类") {
                Picker("分类", selection: $category) {
                    ForEach(ExpenseCategory.allCases) { category in
                        Text("\(category.emoji) \(category.title)").tag(category)
                    }
                }
                .pickerStyle(.menu)
            }

            Section("消费时间") {
                DatePicker("时间", selection: $spentAt)
            }

            Section("备注") {
                TextField("这一笔花在哪了？", text: $note, axis: .vertical)
            }

            Section {
                Button(role: .destructive) {
                    showDeleteConfirm = true
                } label: {
                    Label("删除这条记录", systemImage: "trash")
                }
            }
        }
        .appBackground()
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
        .fullScreenCover(isPresented: $showZoom) {
            // 全屏查看截图：可捏合缩放，点击图片或右上角玻璃按钮关闭
            if let data = record.thumbnail, let image = UIImage(data: data) {
                ZoomableImageView(image: image, onClose: { showZoom = false })
            }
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

/// 全屏查看截图（支持持久双指缩放、拖动平移与双击放大，右上角是液态玻璃关闭按钮）
struct ZoomableImageView: View {
    let image: UIImage
    var onClose: () -> Void

    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .onTapGesture(count: 2) {
                    withAnimation(.spring) {
                        if scale > 1.01 {
                            resetZoom()
                        } else {
                            scale = 2.5
                            lastScale = 2.5
                        }
                    }
                }
                .onTapGesture(count: 1) {
                    if scale <= 1.01 {
                        onClose()
                    } else {
                        withAnimation(.spring) { resetZoom() }
                    }
                }
                .gesture(
                    MagnifyGesture()
                        .onChanged { value in
                            scale = max(1, min(5, lastScale * value.magnification))
                        }
                        .onEnded { _ in
                            lastScale = scale
                            if scale <= 1.01 {
                                withAnimation(.spring) { resetZoom() }
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 10)
                        .onChanged { value in
                            guard scale > 1.01 else { return }
                            offset = CGSize(
                                width: lastOffset.width + value.translation.width,
                                height: lastOffset.height + value.translation.height
                            )
                        }
                        .onEnded { _ in
                            guard scale > 1.01 else { return }
                            lastOffset = offset
                        }
                )

            // 液态玻璃关闭按钮，悬浮在黑色背景上
            VStack {
                HStack {
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .padding(10)
                    }
                    .buttonStyle(.glass)
                    .padding(.trailing, 20)
                    .padding(.top, 12)
                    .accessibilityLabel("关闭")
                }
                Spacer()
            }
        }
    }

    private func resetZoom() {
        scale = 1
        lastScale = 1
        offset = .zero
        lastOffset = .zero
    }
}
