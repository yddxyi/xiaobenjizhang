import Foundation
import SwiftData
import Combine
import UIKit

/// 「记一笔」页面的逻辑层（ViewModel）
///
/// 职责：
/// 1. 保存用户输入的金额 / 分类 / 时间 / 备注；
/// 2. 收到图片后调用 OCR 服务，把识别结果自动填进表单；
/// 3. 用 Combine 做"金额输入防抖清洗"——停顿 0.3 秒后自动去掉非法字符。
@MainActor
final class AddExpenseViewModel: ObservableObject {

    // MARK: - 表单状态

    /// 用户输入的金额文本（保持字符串，输入过程中允许出现临时的非法字符）
    @Published var amountText = ""
    /// 消费时间
    @Published var spentAt = Date.now
    /// 备注
    @Published var note = ""
    /// 选中的分类（默认「餐饮」，最常用）
    @Published var category: ExpenseCategory = .food

    // MARK: - 识别状态

    /// 识别出的原图预览（界面上显示的图）
    @Published private(set) var previewImage: UIImage?
    /// 将要存进数据库的缩略图
    @Published private(set) var thumbnailData: Data?
    /// 是否正在识别
    @Published private(set) var isScanning = false
    /// 识别出的原文（折叠展示，让用户知道 App "看"到了什么）
    @Published private(set) var recognizedTextPreview: String?
    /// 识别出的多个金额候选（超过 1 个时提示用户选择）
    @Published private(set) var amountCandidates: [AmountCandidate] = []
    /// 是否需要弹窗让用户挑选金额（识别到多个金额时置为 true）
    @Published var showAmountPicker = false
    /// 识别失败的提示
    @Published private(set) var scanErrorMessage: String?

    // MARK: - 异步任务

    /// 当前正在进行的 OCR 识别任务（重新选图或清除图片时自动取消）
    private var scanTask: Task<Void, Never>?

    init() {
        // 防抖：金额输入停顿 0.3 秒后，自动清洗成合法格式
        // （例如输入 "12..5" 会被清理成 "12.5"，"¥9.9" 清理成 "9.9"）
        // filter 保证清洗结果和当前内容一样时不再写回，避免无限循环。
        // assign(to: &...) 会自动管理这条订阅的生命周期，无需手动 store。
        $amountText
            .dropFirst()                       // 不处理初始空值
            .removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .map(Self.sanitizeAmountText)
            .removeDuplicates()
            .filter { [weak self] cleaned in
                cleaned != (self?.amountText ?? "")
            }
            .assign(to: &$amountText)
    }

    // MARK: - 金额处理

    /// 解析用户输入的金额；不合法时返回 nil
    var validAmount: Double? {
        let cleaned = amountText.trimmingCharacters(in: .whitespaces)
        guard let value = Double(cleaned), ExpenseRecord.isValidAmount(value) else { return nil }
        return value
    }

    /// 清洗金额文本：只保留数字和第一个小数点
    static func sanitizeAmountText(_ text: String) -> String {
        var result = ""
        var hasDot = false
        for ch in text {
            if ch.isNumber {
                result.append(ch)
            } else if ch == "." && !hasDot {
                result.append(ch)
                hasDot = true
            }
        }
        return result
    }

    // MARK: - 图片识别

    /// 收到图片后：后台并行生成缩略图并执行 OCR 识别，完成后回填表单
    func processImage(_ data: Data) {
        guard !data.isEmpty else { return }

        scanTask?.cancel()
        isScanning = true
        scanErrorMessage = nil
        recognizedTextPreview = nil
        amountCandidates = []
        showAmountPicker = false
        previewImage = nil
        thumbnailData = nil

        scanTask = Task { [weak self] in
            async let imagePrep = Task.detached(priority: .userInitiated) { () -> (Data?, UIImage?) in
                let thumb = ThumbnailGenerator.thumbnail(from: data)
                // 预览图优先使用 1/4 尺寸缩略图，避免 4800 万像素原图在主线程占用大量内存
                let preview = thumb.flatMap(UIImage.init(data:)) ?? UIImage(data: data)
                return (thumb, preview)
            }.value

            do {
                let info = try await ReceiptScanner.scan(imageData: data)
                let (thumb, preview) = await imagePrep
                guard !Task.isCancelled, let self else { return }
                self.thumbnailData = thumb
                self.previewImage = preview
                self.amountCandidates = info.amountCandidates
                if info.amountCandidates.count > 1 {
                    // 识别到多个金额时不擅自替用户拍板，弹窗并展示候选列表让用户选择
                    self.amountText = ""
                    self.showAmountPicker = true
                } else if let amount = info.amount {
                    self.amountText = String(format: "%.2f", amount)
                }
                if let date = info.spentAt {
                    self.spentAt = date
                }
                self.recognizedTextPreview = String(info.rawText.prefix(300))
                self.isScanning = false
            } catch is CancellationError {
                return
            } catch {
                let (thumb, preview) = await imagePrep
                guard !Task.isCancelled, let self else { return }
                self.thumbnailData = thumb
                self.previewImage = preview
                self.scanErrorMessage = error.localizedDescription
                self.isScanning = false
            }
        }
    }

    /// 选择一个识别出的候选金额
    func selectAmountCandidate(_ candidate: AmountCandidate) {
        amountText = String(format: "%.2f", candidate.amount)
        showAmountPicker = false
    }

    /// 当前输入的金额是否对应某个候选
    func isSelectedCandidate(_ candidate: AmountCandidate) -> Bool {
        guard let current = validAmount else { return false }
        return Int((current * 100).rounded()) == candidate.id
    }

    /// 清除当前已选截图与识别结果
    func clearImage() {
        scanTask?.cancel()
        scanTask = nil
        previewImage = nil
        thumbnailData = nil
        recognizedTextPreview = nil
        amountCandidates = []
        showAmountPicker = false
        scanErrorMessage = nil
        isScanning = false
    }

    // MARK: - 保存

    /// 把表单内容存进数据库（金额合法性由界面提前校验）
    func save(context: ModelContext) throws {
        guard let amount = validAmount else {
            throw AddError.invalidAmount
        }
        let record = ExpenseRecord(
            amount: amount,
            spentAt: spentAt,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            category: category,
            thumbnail: thumbnailData
        )
        context.insert(record)
        try context.save()
    }

    enum AddError: LocalizedError {
        case invalidAmount
        var errorDescription: String? {
            switch self {
            case .invalidAmount: "请输入正确的金额，例如 25.5"
            }
        }
    }
}
