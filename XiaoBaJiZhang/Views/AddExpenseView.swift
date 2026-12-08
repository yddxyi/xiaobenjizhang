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
                // ① 金额（拍小票识别按钮在金额右侧）
                Section("金额") {
                    HStack(spacing: 6) {
                        Text("¥")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("0.00", text: $viewModel.amountText)
                            .keyboardType(.decimalPad)
                            .font(.title2.weight(.bold))

                        // 拍小票 / 选账单截图，自动识别
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            Image(systemName: "doc.text.viewfinder")
                                .font(.title3)
                                .foregroundStyle(Design.accent)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("拍小票识别")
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

                    if let preview = viewModel.previewImage {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 160)
                            .clipShape(RoundedRectangle(cornerRadius: Design.smallRadius, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                Button {
                                    viewModel.clearImage()
                                    pickerItem = nil
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(.white, .black.opacity(0.55))
                                        .padding(8)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("移除截图")
                            }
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

                // ② 分类（小方块网格，点一下就选中；默认已选「餐饮」）
                Section("分类") {
                    categoryGrid
                        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                }

                // ③ 消费时间
                Section("消费时间") {
                    DatePicker("时间", selection: $viewModel.spentAt)
                }

                // ④ 备注
                Section("备注") {
                    TextField("比如：和同学吃麻辣烫", text: $viewModel.note)
                }
            }
            .appBackground()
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

    // MARK: - 分类网格

    /// GlassEffectContainer 让所有玻璃方块共享同一个"玻璃环境"：
    /// 方块之间的间距、融合过渡都由系统统一协调，视觉上更整齐
    private var categoryGrid: some View {
        GlassEffectContainer(spacing: Design.rowSpacing) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: Design.rowSpacing)], spacing: Design.rowSpacing) {
                ForEach(ExpenseCategory.allCases) { category in
                    let isSelected = viewModel.category == category
                    Button {
                        viewModel.category = category
                    } label: {
                        VStack(spacing: 6) {
                            Text(category.emoji).font(.title2)
                            Text(category.title).font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    // 液态玻璃：选中的方块染上主题蓝 tint，未选中是普通玻璃
                    .glassEffect(
                        isSelected ? .regular.tint(Design.accent) : .regular,
                        in: RoundedRectangle(cornerRadius: Design.smallRadius, style: .continuous)
                    )
                    .overlay(alignment: .topTrailing) {
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.2), radius: 1)
                                .padding(5)
                        }
                    }
                    .foregroundStyle(isSelected ? .white : .primary)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }
}
