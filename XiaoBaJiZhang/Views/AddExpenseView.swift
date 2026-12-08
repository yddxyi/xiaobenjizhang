import SwiftUI
import SwiftData
import PhotosUI

/// 「记一笔」页面：可以手动填写，也可以从相册选一张账单截图自动识别
struct AddExpenseView: View {

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @StateObject private var viewModel = AddExpenseViewModel()
    @State private var pickerItem: PhotosPickerItem?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                // ① 消费金额、消费时间、分类、备注（一行一个，左文字右输入）
                Section {
                    ExpenseFormFields(
                        amountText: $viewModel.amountText,
                        spentAt: $viewModel.spentAt,
                        category: $viewModel.category,
                        note: $viewModel.note
                    )
                }

                // ② 本地 OCR 识别账单截图（仅识别文字，不保存图片）
                Section {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("识别账单截图（自动填金额和时间）", systemImage: "doc.text.viewfinder")
                    }

                    if viewModel.isScanning {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("正在识别金额和时间…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let scanError = viewModel.scanErrorMessage {
                        Label(scanError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }

                    if viewModel.amountCandidates.count > 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("图片中有多个金额，请选择正确的一笔：")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(Array(viewModel.amountCandidates.enumerated()), id: \.element.id) { index, candidate in
                                        let isPicked = viewModel.isSelectedCandidate(candidate)
                                        Button {
                                            viewModel.selectAmountCandidate(candidate)
                                        } label: {
                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 4) {
                                                    Text("¥\(candidate.amount, format: .number.precision(.fractionLength(2)))")
                                                        .font(.subheadline.weight(.semibold))
                                                        .monospacedDigit()
                                                    if index == 0 {
                                                        Text("推荐")
                                                            .font(.caption2.weight(.medium))
                                                            .padding(.horizontal, 5)
                                                            .padding(.vertical, 1)
                                                            .background(isPicked ? .white.opacity(0.25) : Design.accent.opacity(0.15), in: Capsule())
                                                    }
                                                }
                                                if !candidate.context.isEmpty {
                                                    Text(candidate.context)
                                                        .font(.caption2)
                                                        .lineLimit(1)
                                                        .opacity(0.8)
                                                }
                                            }
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                        }
                                        .buttonStyle(.plain)
                                        .glassEffect(
                                            isPicked ? .regular.tint(Design.accent) : .regular,
                                            in: RoundedRectangle(cornerRadius: Design.smallRadius, style: .continuous)
                                        )
                                        .foregroundStyle(isPicked ? .white : .primary)
                                        .accessibilityAddTraits(isPicked ? .isSelected : [])
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }

                    if let rawText = viewModel.recognizedTextPreview {
                        DisclosureGroup("看看识别到了什么文字") {
                            Text(rawText)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                        }
                        .font(.footnote)
                    }
                }
            }
            .navigationTitle("记一笔")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // 金额没填好之前，保存按钮是灰的
                    // .glassProminent：iOS 26 的"强调玻璃"按钮，自动染上全局主题蓝 tint
                    Button("保存") { saveAndClose() }
                        .buttonStyle(.glassProminent)
                        .disabled(viewModel.validAmount == nil)
                }
            }
            .onChange(of: pickerItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        viewModel.processImage(data)
                    } else {
                        errorMessage = "读取照片失败，请再试一次"
                    }
                    pickerItem = nil
                }
            }
            .alert("提示", isPresented: Binding(
                get: { errorMessage != nil },
                set: { _ in errorMessage = nil }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .confirmationDialog(
                "图片中有多个金额，请选择这一笔的金额",
                isPresented: $viewModel.showAmountPicker,
                titleVisibility: .visible
            ) {
                ForEach(Array(viewModel.amountCandidates.enumerated()), id: \.element.id) { index, candidate in
                    let amountLabel = candidate.amount.formatted(.number.precision(.fractionLength(2)))
                    let prefix = index == 0 ? "推荐 · " : ""
                    let suffix = candidate.context.isEmpty ? "" : "（\(candidate.context)）"
                    Button("¥\(amountLabel)  \(prefix)\(suffix)") {
                        viewModel.selectAmountCandidate(candidate)
                    }
                }
                Button("稍后自己选/手动输入", role: .cancel) {}
            }
        }
    }

    // MARK: - 操作

    private func saveAndClose() {
        do {
            try viewModel.save(context: modelContext)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
