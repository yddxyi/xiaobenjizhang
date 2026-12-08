import SwiftUI

/// 全局视觉规范（Design Tokens）
///
/// 为什么需要它？
/// 如果每个页面各写各的圆角、间距，视觉上就会"对不齐"。
/// 所有页面统一从这里取值，卡片、方块、图片的圆角和留白才会
/// 看起来像一个整体——这就是"视觉对齐"。
enum Design {
    /// 玻璃大卡片（本周消费卡）的圆角
    static let cornerRadius: CGFloat = 24
    /// 小元素（分类方块、缩略图、图片预览）的圆角
    static let smallRadius: CGFloat = 12
    /// 卡片标准内边距
    static let cardPadding: CGFloat = 20
    /// 列表行内元素的统一间距
    static let rowSpacing: CGFloat = 12

    /// 全局主题色：#43B6E4（清新蓝）
    static let accent = Color(red: 67 / 255.0, green: 182 / 255.0, blue: 228 / 255.0)

    /// 本周消费卡片的玻璃 tint：主题色稍加深一点，保证白字在任何背景下都清晰
    static let accentTint = Color(red: 41 / 255.0, green: 158 / 255.0, blue: 212 / 255.0)
}

/// 全局中文格式化器
///
/// 无论系统语言设置是什么，App 里所有日期时间一律显示简体中文。
enum Formatters {
    /// 固定简体中文（中国内地）区域设置
    static let zhCN = Locale(identifier: "zh_CN")

    /// 时刻：14:30
    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute().locale(zhCN))
    }

    /// 月日：10月24日
    static func monthDay(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().locale(zhCN))
    }

    /// 完整日期：2026年10月24日
    static func fullDate(_ date: Date) -> String {
        date.formatted(.dateTime.year().month().day().locale(zhCN))
    }
}

/// 全局背景图（吉伊透明底图，自动随浅色/深色模式切换资源并铺在系统分组底色上）
struct AppBackgroundView: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(.systemGroupedBackground)

            Image("AppBackground")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 430)
                .opacity(colorScheme == .dark ? 0.70 : 0.95)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// 为列表或表单铺上透明角色背景图（自动适配浅色与深色模式）
    func appBackground() -> some View {
        scrollContentBackground(.hidden)
            .background { AppBackgroundView() }
    }
}
