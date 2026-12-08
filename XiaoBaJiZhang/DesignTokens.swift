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

    /// 全局主题色：取自小八图片天蓝色调（浅色清晰天蓝 #5DA8FA，深色柔亮天蓝 #AAD3FF）
    static let accent = Color("AccentColor")

    /// 本周消费卡片的玻璃 tint：浅色采用图片原背景色 #AAD3FF，深色使用同色系深天蓝 #305680
    static let cardTintLight = Color(red: 170 / 255.0, green: 211 / 255.0, blue: 255 / 255.0)
    static let cardTintDark = Color(red: 48 / 255.0, green: 86 / 255.0, blue: 128 / 255.0)

    /// 浅色天蓝卡片上的主文字色（深海军蓝，确保在浅蓝底与小八白色脸上均清晰可读）
    static let cardInkLight = Color(red: 24 / 255.0, green: 44 / 255.0, blue: 68 / 255.0)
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
