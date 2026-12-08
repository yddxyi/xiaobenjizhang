import SwiftUI
import SwiftData
import os

/// 周统计的小工具（周一作为一周的开始，符合国内习惯）
enum WeekStats {

    /// 用"周一开头"的日历
    static var calendar: Calendar {
        var c = Calendar.current
        c.firstWeekday = 2 // 2 = 周一
        return c
    }

    /// 某个日期所在周的「周一 0 点」
    static func mondayStart(of date: Date) -> Date {
        let comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return calendar.date(from: comps) ?? calendar.startOfDay(for: date)
    }

    /// 一周的区间（含头不含尾：[周一 0 点, 下周一 0 点)）
    static func weekInterval(of date: Date) -> DateInterval {
        let start = mondayStart(of: date)
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start
        return DateInterval(start: start, end: end)
    }

    /// 计算某个日期所在周相对当前周的偏移（0 = 本周，负数 = 过去的周）
    static func weekOffset(for date: Date, relativeTo now: Date = .now) -> Int {
        let from = mondayStart(of: date)
        let to = mondayStart(of: now)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        guard days > 0 else { return 0 }
        return -Int((Double(days) / 7.0).rounded())
    }
}

/// 主页顶部的周消费卡片：周总金额 + 各分类消费（无比例数字）。
/// 支持**左右滑动切换上一周 / 下一周**（下一周最多回到本周）。
/// 点击分类行 → 以 App Store 风格的半屏悬浮卡片展示该周该分类的账单明细。
struct WeekSummaryCard: View {

    let records: [ExpenseRecord]
    /// 当前查看的周：0 = 本周，-1 = 上周，-2 = 两周前……（不会超过本周）
    var weekOffset: Int
    /// 滑动/点击切换周时回调（由主页钳制不超过本周）
    var onWeekChange: (Int) -> Void
    /// 点击某个分类时回调（主页弹出半屏明细）
    var onSelectCategory: (ExpenseCategory) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var cardTint: Color { isDark ? Design.cardTintDark : Design.cardTintLight }
    private var primaryInk: Color { isDark ? .white : Design.cardInkLight }

    // MARK: - 统计数据

    /// 所查看周里的任意一天（用来推算该周的区间）
    private var referenceDate: Date {
        WeekStats.calendar.date(byAdding: .day, value: weekOffset * 7, to: .now) ?? .now
    }

    private var interval: DateInterval { WeekStats.weekInterval(of: referenceDate) }

    private var weekRecords: [ExpenseRecord] {
        records.filter { interval.contains($0.spentAt) }
    }

    private var weekTotal: Double { weekRecords.reduce(0) { $0 + $1.amount } }

    private var weekCount: Int { weekRecords.count }

    /// 所查看周的上一周总额（做环比）
    private var previousWeekTotal: Double {
        guard let prevMonday = WeekStats.calendar.date(byAdding: .day, value: -7, to: interval.start) else { return 0 }
        let prev = WeekStats.weekInterval(of: prevMonday)
        return records.filter { prev.contains($0.spentAt) }.reduce(0) { $0 + $1.amount }
    }

    private var comparisonText: String? {
        guard previousWeekTotal > 0 else { return nil }
        let percent = Int(((weekTotal - previousWeekTotal) / previousWeekTotal * 100).rounded())
        if percent > 0 {
            return "比前一周多 \(percent)% ↑"
        } else if percent < 0 {
            return "比前一周少 \(abs(percent))% ↓"
        } else {
            return "与前一周持平"
        }
    }

    /// 最早可以翻到的周（以最早一条账单所在周为准；没有账单时只能看本周）
    private var earliestWeekOffset: Int {
        guard let earliest = records.min(by: { $0.spentAt < $1.spentAt })?.spentAt else { return 0 }
        return WeekStats.weekOffset(for: earliest)
    }

    /// 统一在这里钳制周偏移：不能到未来，也不能早于最早有账单的周
    private func clamped(_ offset: Int) -> Int {
        max(earliestWeekOffset, min(0, offset))
    }

    /// 卡片标题：本周 / 上周 / 更早的显示日期（每一周都有明确的标识）
    private var titleText: String {
        switch weekOffset {
        case 0: return "本周消费"
        case -1: return "上周消费"
        default:
            return "\(Formatters.monthDay(interval.start))那周消费"
        }
    }

    /// 所查看周的日期范围（周一 ~ 周日）
    private var dateRangeText: String {
        let end = WeekStats.calendar.date(byAdding: .day, value: 6, to: interval.start) ?? .now
        return "\(Formatters.monthDay(interval.start)) – \(Formatters.monthDay(end))"
    }

    /// 该周各分类消费，从多到少（单趟聚合，只列有消费的分类）
    private var categoryTotals: [(category: ExpenseCategory, total: Double)] {
        var totals: [ExpenseCategory: Double] = [:]
        for record in weekRecords {
            totals[record.category, default: 0] += record.amount
        }
        return totals
            .filter { $0.value > 0 }
            .map { (category: $0.key, total: $0.value) }
            .sorted { $0.total > $1.total }
    }

    // MARK: - 界面

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 第一行：标题 + 周切换箭头 + 日期范围
            HStack(spacing: 6) {
                Text(titleText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(primaryInk.opacity(0.9))

                // 左右箭头切换上一周 / 下一周（也可以直接滑动卡片）
                // 更早方向翻到最早有账单的周就停；更近方向最多回到本周。
                // 必须用 .plain 样式：否则 List 行内默认按钮会把"整行点击"都算到按钮上
                HStack(spacing: 0) {
                    Button {
                        onWeekChange(clamped(weekOffset - 1))   // 更早的一周
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.footnote.weight(.bold))
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                    .disabled(weekOffset <= earliestWeekOffset)
                    .accessibilityLabel("上一周")

                    Button {
                        onWeekChange(clamped(weekOffset + 1))   // 更近的一周
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.bold))
                            .padding(6)
                    }
                    .buttonStyle(.plain)
                    .disabled(weekOffset >= 0)
                    .accessibilityLabel("下一周")
                }
                .foregroundStyle(primaryInk.opacity(0.9))

                Spacer()
                Text(dateRangeText)
                    .font(.caption2)
                    .foregroundStyle(primaryInk.opacity(0.68))
            }

            // 第二行：总金额
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("¥")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(primaryInk.opacity(0.85))
                Text(weekTotal, format: .number.precision(.fractionLength(2)))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundStyle(primaryInk)
                    .contentTransition(.numericText())
            }

            // 第三行：笔数 + 与前一周对比
            HStack(spacing: 10) {
                Text("共 \(weekCount) 笔")
                if let comparison = comparisonText {
                    Text(comparison)
                }
                Spacer()
            }
            .font(.footnote)
            .foregroundStyle(primaryInk.opacity(0.85))

            Divider().overlay(primaryInk.opacity(isDark ? 0.30 : 0.18))

            // 第四行起：各分类消费（点击弹出该周该分类的账单明细）
            if categoryTotals.isEmpty {
                Text("这一周还没有分类账单，记一笔试试")
                    .font(.footnote)
                    .foregroundStyle(primaryInk.opacity(0.78))
            } else {
                ForEach(categoryTotals, id: \.category) { item in
                    Button {
                        onSelectCategory(item.category)
                    } label: {
                        categoryRow(item.category, total: item.total)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(Design.cardPadding)
        // 右下角一半位置放小八插画（随卡片圆角裁剪，不遮挡交互）
        .background(alignment: .bottomTrailing) {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    Spacer()
                    Image("WeekCardMascot")
                        .resizable()
                        .scaledToFit()
                        .frame(
                            maxWidth: geo.size.width * 0.50,
                            maxHeight: geo.size.height * 0.88,
                            alignment: .bottomTrailing
                        )
                        .opacity(isDark ? 0.48 : 0.82)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: Design.cornerRadius, style: .continuous))
        // 左右滑动切换周：只在"明确的横向滑动"时响应（横向距离足够大、且远大于纵向距离），
        // 用 simultaneousGesture 避免抢占列表的上下滚动手势
        .simultaneousGesture(
            DragGesture(minimumDistance: 30).onEnded { value in
                let width = value.translation.width
                let height = value.translation.height
                guard abs(width) > 60, abs(width) > abs(height) * 2 else { return }
                if width < 0 {
                    onWeekChange(clamped(weekOffset + 1))   // 左滑 = 更近的一周
                } else {
                    onWeekChange(clamped(weekOffset - 1))   // 右滑 = 更早的一周
                }
            }
        )
        // iOS 26 液态玻璃（Liquid Glass）：染上图片天蓝色调的实时玻璃
        .glassEffect(
            .regular.tint(cardTint).interactive(),
            in: RoundedRectangle(cornerRadius: Design.cornerRadius, style: .continuous)
        )
        .shadow(color: .black.opacity(isDark ? 0.25 : 0.10), radius: 1.5, y: 1)
    }

    /// 单个分类行：emoji + 名称 + 金额条（不显示百分比数字）+ 金额
    private func categoryRow(_ category: ExpenseCategory, total: Double) -> some View {
        let fraction: Double = weekTotal > 0 ? total / weekTotal : 0
        return HStack(spacing: 10) {
            Text(category.emoji)
                .font(.title3)

            VStack(alignment: .leading, spacing: 4) {
                Text(category.title)
                    .font(.subheadline.weight(.medium))
                // 金额条：底轨半透明，前景按占比填充（仅视觉，不显示数字）
                ZStack(alignment: .leading) {
                    Capsule().fill(primaryInk.opacity(isDark ? 0.25 : 0.14)).frame(width: 110, height: 6)
                    Capsule().fill(primaryInk.opacity(isDark ? 0.95 : 0.85)).frame(width: max(6, 110 * fraction), height: 6)
                }
            }

            Spacer()

            Text("¥\(total, format: .number.precision(.fractionLength(2)))")
                .font(.body.weight(.semibold))
                .monospacedDigit()

            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(primaryInk.opacity(0.6))
        }
        .foregroundStyle(primaryInk)
        .contentShape(Rectangle())
    }
}

/// 分类明细半屏卡片（App Store 风格悬浮在主页上，下滑即关闭）
struct CategoryWeekDetailView: View {

    let category: ExpenseCategory
    /// 要查看的那一周的周一 0 点
    let weekStart: Date

    /// 仅向数据库请求这一周的记录（按时间倒序），避免全表扫描
    @Query private var weekRecords: [ExpenseRecord]

    @Environment(\.modelContext) private var modelContext
    @State private var deleteError: String?

    private static let logger = Logger(subsystem: "com.xiaobajizhang.app", category: "category-detail")

    init(category: ExpenseCategory, weekStart: Date) {
        self.category = category
        self.weekStart = weekStart
        let interval = WeekStats.weekInterval(of: weekStart)
        let start = interval.start
        let end = interval.end
        _weekRecords = Query(
            filter: #Predicate<ExpenseRecord> { record in
                record.spentAt >= start && record.spentAt < end
            },
            sort: \ExpenseRecord.spentAt,
            order: .reverse
        )
    }

    /// 该周该分类的账单（新的在前；保留历史自定义分类归入「其他」的兼容）
    private var items: [ExpenseRecord] {
        weekRecords.filter { $0.category == category }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(items) { record in
                        NavigationLink {
                            ExpenseDetailView(record: record)
                        } label: {
                            ExpenseRow(record: record)
                        }
                    }
                    .onDelete { offsets in
                        deleteItems(at: offsets)
                    }
                } header: {
                    let total = items.reduce(0) { $0 + $1.amount }
                    return Text("\(category.emoji) \(category.title) · 共 \(items.count) 笔 · ¥\(total, format: .number.precision(.fractionLength(2)))")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("\(category.emoji) \(category.title)")
            .navigationBarTitleDisplayMode(.inline)
            .alert("出错了", isPresented: Binding(
                get: { deleteError != nil },
                set: { _ in deleteError = nil }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(deleteError ?? "")
            }
        }
        // 半屏悬浮卡片：往下拉到底直接关闭（App Store 那种效果）
        .presentationDetents([.medium, .large])
    }

    private func deleteItems(at offsets: IndexSet) {
        let snapshot = items
        for index in offsets where snapshot.indices.contains(index) {
            modelContext.delete(snapshot[index])
        }
        do {
            try modelContext.save()
        } catch {
            Self.logger.error("删除分类明细失败: \(error.localizedDescription, privacy: .public)")
            deleteError = "删除失败：\(error.localizedDescription)"
        }
    }
}
