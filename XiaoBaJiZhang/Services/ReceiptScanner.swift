import Foundation
import Vision
import os

/// 识别出的金额候选（去重后展示给用户挑选）
struct AmountCandidate: Identifiable, Hashable {
    /// 金额数值（单位：元）
    let amount: Double
    /// 识别原文中对应的那一行简短上下文（如 `"实付 ¥53.00"`），方便用户分辨
    let context: String

    /// 以「分」为单位去重标识，避免同一个金额在候选列表重复出现
    var id: Int { Int((amount * 100).rounded()) }
}

/// 一次小票识别的结果
struct ReceiptInfo {
    /// 推荐金额（识别不到为 nil，由调用方决定是否追问用户）
    var amount: Double?
    /// 全部识别出的候选金额（已按分去重，推荐金额排第一；超过 1 个时提示用户选择）
    var amountCandidates: [AmountCandidate] = []
    /// 识别出的消费时间（识别不到为 nil）
    var spentAt: Date?
    /// 识别出的全部文字（调试 / 展示"识别原文"用）
    var rawText: String
}

/// 小票识别器：截图 → 文字 → 金额 / 时间 / 分类
///
/// 全部在手机本地用 Apple 的 Vision 框架完成，不上传网络。
/// 解析规则与 tools/test_parser.py 保持一致（该脚本用于在 PC 上做算法回归测试）。
enum ReceiptScanner {

    static let logger = Logger(subsystem: "com.xiaobajizhang.app", category: "ocr")

    /// 识别失败的友好错误
    struct ScanError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    // MARK: - 主入口

    /// 识别一张小票/账单截图
    /// - Parameter imageData: 图片的二进制数据（PNG / JPEG 均可）
    /// - Returns: 识别结果（金额、时间、分类、原文）
    static func scan(imageData: Data) async throws -> ReceiptInfo {
        guard !imageData.isEmpty else {
            throw ScanError(message: "图片数据为空，请重新选择图片")
        }

        // OCR 是计算密集型任务，放到后台线程执行，避免卡住界面或快捷指令
        let lines: [String] = try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate          // 精准模式，小票数字更可靠
            // 注意：语言修正（usesLanguageCorrection）依赖的语言模型可能触发系统按需下载、
            // 弹出联网权限。为了"零联网"这里保持关闭，代价是潦草字迹的纠错弱一点。
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]

            // 用 Data 直接构建，Vision 会自动处理图片方向（横拍竖拍都正确）
            let handler = VNImageRequestHandler(data: imageData, options: [:])
            try handler.perform([request])

            return request.results?.compactMap { $0.topCandidates(1).first?.string } ?? []
        }.value

        let text = lines.joined(separator: "\n")
        logger.info("OCR 完成，共识别 \(lines.count) 行文字")

        guard !text.isEmpty else {
            throw ScanError(message: "图片里没有识别到文字，请确认是账单截图")
        }

        // 解析前先归一化（全角转半角），提升各种 App 截图的兼容性
        let normalized = normalize(text)
        let parsed = parseAmountCandidates(in: normalized)

        return ReceiptInfo(
            amount: parsed.primary,
            amountCandidates: parsed.candidates,
            spentAt: parseDate(in: normalized),
            rawText: text
        )
    }

    /// 全角字符 → 半角（OCR 常见：１２８．００ → 128.00）
    private static func normalize(_ text: String) -> String {
        String(text.map { ch -> Character in
            guard let scalar = ch.unicodeScalars.first else { return ch }
            let value = scalar.value
            // 全角数字 ０-９（0xFF10-0xFF19）→ 半角
            if (0xFF10...0xFF19).contains(value), let half = Unicode.Scalar(value - 0xFEE0) {
                return Character(half)
            }
            switch scalar {
            case "．": return "."     // 全角句号 → 小数点
            case "／": return "/"     // 全角斜杠
            case "－": return "-"     // 全角连字符
            default:  return ch
            }
        })
    }

    // MARK: - 金额解析

    /// 金额候选的选择策略
    private enum PickStrategy {
        case last   // 取最后一条（"实付"通常在账单靠下）
        case max    // 取最大（总价一般是最大的那个数字）
    }

    /// ① 关键词规则。注意 `(?!时间|日期|…)` 这个"守卫"：
    /// 像"付款时间 2026-10-24"里的"付款"后面跟的是时间标签，
    /// 没有守卫的话 2026 会被当成金额——这是最常见的"金额识别成日期"的原因。
    private static let keywordPattern =
        #"(?:实付|实收款?|合计|总计|小计|应付|待付款?|付款|收款|金额|支付)(?!时间|日期|单号|订单|流水|号码|编号|方式|工具|账户|账号|卡号|交易号|序列号)[^0-9¥￥$\n]{0,8}[¥￥$]?\s*([0-9]{1,9}(?:[,，][0-9]{3})*(?:\.[0-9]{1,2})?)"#

    /// ② 货币符号规则：¥ ￥ $ 后面的数字
    private static let symbolPattern =
        #"[¥￥$]\s*([0-9]{1,9}(?:[,，][0-9]{3})*(?:\.[0-9]{1,2})?)"#

    /// ③ "12.50 元"写法
    private static let yuanPattern =
        #"([0-9]{1,9}(?:[,，][0-9]{3})*(?:\.[0-9]{1,2}))\s*元"#

    /// ④ 兜底：孤立的两位小数数字（排除版本号/IP 等后接小数点的情况）。
    /// 很多截图裁剪后只剩一个"大字金额"，没有 ¥ 也没有文字标签，靠这条兜住。
    private static let bareNumberPattern =
        #"(?<![0-9.])([0-9]{1,7}\.[0-9]{2})(?![0-9.%‰年月日时])"#

    private static let keywordRegex = try? NSRegularExpression(pattern: keywordPattern)
    private static let symbolRegex = try? NSRegularExpression(pattern: symbolPattern)
    private static let yuanRegex = try? NSRegularExpression(pattern: yuanPattern)
    private static let bareNumberRegex = try? NSRegularExpression(pattern: bareNumberPattern)

    /// 从文字里解析消费金额（规则顺序即优先级）
    static func parseAmount(in text: String) -> Double? {
        parseAmountCandidates(in: text).primary
    }

    /// 从文字里解析主推荐金额以及全部去重候选（有多个候选时交由用户挑选）
    static func parseAmountCandidates(in text: String) -> (primary: Double?, candidates: [AmountCandidate]) {
        let primary =
            pickAmount(regex: keywordRegex, in: text, strategy: .last)
            ?? pickAmount(regex: symbolRegex, in: text, strategy: .max)
            ?? pickAmount(regex: yuanRegex, in: text, strategy: .max)
            ?? pickAmount(regex: bareNumberRegex, in: text, strategy: .max)

        var collected: [AmountCandidate] = []
        for regex in [keywordRegex, symbolRegex, yuanRegex].compactMap({ $0 }) {
            collected.append(contentsOf: validCandidates(regex: regex, in: text))
        }
        // 只有在关键词 / 货币符号 / xx元 均未命中时，才回退到裸数字收集，避免单价/重量等杂数字干扰
        if collected.isEmpty, let bareNumberRegex {
            collected.append(contentsOf: validCandidates(regex: bareNumberRegex, in: text))
        }

        // 按「分」去重，保留高优先级规则提取出的行上下文
        var byCents: [Int: AmountCandidate] = [:]
        var orderedCents: [Int] = []
        for item in collected {
            let cents = item.id
            if byCents[cents] == nil {
                byCents[cents] = item
                orderedCents.append(cents)
            }
        }

        var candidates = orderedCents.compactMap { byCents[$0] }
        if let primary {
            let primaryCents = Int((primary * 100).rounded())
            if let idx = candidates.firstIndex(where: { $0.id == primaryCents }), idx != 0 {
                let first = candidates.remove(at: idx)
                candidates.insert(first, at: 0)
            }
        }
        return (primary, candidates)
    }

    /// 按预编译正则收集所有合法金额，再按策略挑选
    private static func pickAmount(regex: NSRegularExpression?, in text: String, strategy: PickStrategy) -> Double? {
        guard let regex else { return nil }
        let candidates = validCandidates(regex: regex, in: text).map(\.amount)
        switch strategy {
        case .last: return candidates.last
        case .max:  return candidates.max()
        }
    }

    /// 按正则找出所有合法金额及其所在行上下文（≤0、超过上限的丢弃，比如订单号）
    private static func validCandidates(regex: NSRegularExpression, in text: String) -> [AmountCandidate] {
        var results: [AmountCandidate] = []
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            // 第 1 个捕获组是数字本体；取不到就跳过这一条
            guard match.numberOfRanges > 1,
                  let captured = Range(match.range(at: 1), in: text) else { continue }
            let capturedText = String(text[captured])

            // "2026"这种后面紧跟日期分隔符的是日期片段，跳过（防止把日期当金额）
            if isDateFragment(capturedText, followedByCharAt: captured.upperBound, in: text) {
                continue
            }

            // 去掉千位分隔符（1,234.56 → 1234.56）
            let cleaned = capturedText
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "，", with: "")
            if let value = Double(cleaned), ExpenseRecord.isValidAmount(value) {
                let lineRange = text.lineRange(for: captured)
                let line = text[lineRange]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let context = String(line.prefix(24))
                results.append(AmountCandidate(amount: value, context: context))
            }
        }
        return results
    }

    /// 判断一个数字是不是日期的一部分：4 位年份（19xx/20xx）后面紧跟 年 - . /
    private static func isDateFragment(_ number: String, followedByCharAt end: String.Index, in text: String) -> Bool {
        guard number.count == 4,
              number.hasPrefix("19") || number.hasPrefix("20"),
              Int(number) != nil,
              end < text.endIndex else { return false }
        let next = text[end]
        return next == "年" || next == "-" || next == "." || next == "/"
    }

    // MARK: - 时间解析

    /// 带年份的日期（时间部分可省略）：`2026-10-24 12:30`、`2026年10月24日 12时30分`、`2026.10.24`
    private static let fullDatePattern =
        #"(20[0-9]{2})[年/\-.](1[0-2]|0?[1-9])[月/\-.](3[01]|[12][0-9]|0?[1-9])日?\s*(?:([01]?[0-9]|2[0-3])[:：时]([0-5][0-9])(?:[:：分]([0-5][0-9])分?)?)?"#

    /// 不带年份的日期 + 时间：`10-24 20:15`、`10月24日 08:05`（年份按今年补齐）
    private static let shortDatePattern =
        #"(?<![0-9])(1[0-2]|0?[1-9])[月/-](3[01]|[12][0-9]|0?[1-9])日?\s*([01]?[0-9]|2[0-3])[:：]([0-5][0-9])(?![0-9])"#

    private static let fullDateRegex = try? NSRegularExpression(pattern: fullDatePattern)
    private static let shortDateRegex = try? NSRegularExpression(pattern: shortDatePattern)

    /// 从文字里解析消费时间。
    /// 优先在包含"时间/日期"字样的行里找（最可靠，不会被订单号等干扰），
    /// 找不到再退回全文搜索。
    static func parseDate(in text: String) -> Date? {
        let priorityLines = text
            .components(separatedBy: "\n")
            .filter { $0.contains("时间") || $0.contains("日期") }
        let priorityText = priorityLines.joined(separator: "\n")

        for scope in [priorityText, text] where !scope.isEmpty {
            if let date = firstDate(regex: fullDateRegex, isFullPattern: true, in: scope, defaultYear: nil) {
                return date
            }
            let thisYear = Calendar.current.component(.year, from: .now)
            if let date = firstDate(regex: shortDateRegex, isFullPattern: false, in: scope, defaultYear: thisYear) {
                return date
            }
        }
        return nil
    }

    /// 按预编译正则找到第一个能成功转换的日期
    private static func firstDate(regex: NSRegularExpression?, isFullPattern: Bool, in text: String, defaultYear: Int?) -> Date? {
        guard let regex else { return nil }

        let calendar = Calendar.current
        let now = Date.now
        // 两种正则的捕获组位置不同：full = 年/月/日/时/分；short = 月/日/时/分
        let yearGroup = isFullPattern ? 1 : -1
        let monthGroup = isFullPattern ? 2 : 1
        let dayGroup = isFullPattern ? 3 : 2
        let hourGroup = isFullPattern ? 4 : 3
        let minuteGroup = isFullPattern ? 5 : 4

        func number(_ group: Int, in match: NSTextCheckingResult) -> Int? {
            guard group > 0,
                  group < match.numberOfRanges,
                  let range = Range(match.range(at: group), in: text) else { return nil }
            // 先用 Range 取出子串，再转成整数（转不成返回 nil）
            return Int(text[range])
        }

        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let month = number(monthGroup, in: match),
                  let day = number(dayGroup, in: match) else { continue }

            let year = number(yearGroup, in: match) ?? defaultYear
            guard let year else { continue }

            // 完整日期允许省略时间（回退到当前时分，与 test_parser.py 保持一致）；短日期必须带时间
            let hour: Int
            let minute: Int
            if let h = number(hourGroup, in: match), let m = number(minuteGroup, in: match) {
                hour = h
                minute = m
            } else if isFullPattern {
                let nowHM = calendar.dateComponents([.hour, .minute], from: now)
                hour = nowHM.hour ?? 0
                minute = nowHM.minute ?? 0
            } else {
                continue
            }

            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = day
            components.hour = hour
            components.minute = minute

            // 转换成 Date 后"回读校验"，防止 2 月 31 日这种被日历自动进位成 3 月
            guard let date = calendar.date(from: components) else { continue }
            let roundTrip = calendar.dateComponents([.year, .month, .day], from: date)
            guard roundTrip.year == year, roundTrip.month == month, roundTrip.day == day else {
                continue
            }

            // 不带年份的写法：如果按今年算比现在还晚超过 1 天，认为是去年的账单
            if defaultYear != nil, date.timeIntervalSince(now) > 86_400,
               let lastYear = calendar.date(byAdding: .year, value: -1, to: date) {
                return lastYear
            }
            // 带年份但比现在晚超过 1 天的，多半是误识别，跳过找下一个
            if defaultYear == nil && date.timeIntervalSince(now) > 86_400 {
                continue
            }
            return date
        }
        return nil
    }
}
