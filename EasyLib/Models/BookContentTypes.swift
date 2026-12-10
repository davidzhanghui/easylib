import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum BookFormat: String, Codable, CaseIterable, Identifiable {
    case epub
    case pdf
    case txt

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .epub: return "EPUB"
        case .pdf: return "PDF"
        case .txt: return "TXT"
        }
    }

    var badgeColor: Color {
        switch self {
        case .epub: return WeReadColors.accent
        case .pdf: return WeReadColors.danger
        case .txt: return WeReadColors.accentTeal
        }
    }

    static func from(fileExtension ext: String) -> BookFormat? {
        switch ext.lowercased() {
        case "epub": return .epub
        case "pdf": return .pdf
        case "txt", "text": return .txt
        default: return nil
        }
    }

    static var supportedUTTypes: [UTType] {
        var types: [UTType] = [.pdf, .plainText, .utf8PlainText]
        if let epub = UTType(filenameExtension: "epub") {
            types.insert(epub, at: 0)
        }
        return types
    }
}

enum HighlightColor: String, Codable, CaseIterable, Identifiable {
    case yellow
    case blue
    case pink
    case green

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .yellow: return "暖黄"
        case .blue: return "晴蓝"
        case .pink: return "珊瑚红"
        case .green: return "青玉绿"
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .yellow: return Color(red: 0.910, green: 0.647, blue: 0.353) // #E8A55A
        case .blue: return Color(red: 0.306, green: 0.525, blue: 0.722)   // #4E86B8
        case .pink: return Color(red: 0.800, green: 0.471, blue: 0.361)   // #CC785C
        case .green: return Color(red: 0.365, green: 0.722, blue: 0.651)  // #5DB8A6
        }
    }

    var uiColor: UIColor {
        switch self {
        case .yellow: return UIColor(red: 0.910, green: 0.647, blue: 0.353, alpha: 0.38)
        case .blue: return UIColor(red: 0.306, green: 0.525, blue: 0.722, alpha: 0.32)
        case .pink: return UIColor(red: 0.800, green: 0.471, blue: 0.361, alpha: 0.34)
        case .green: return UIColor(red: 0.365, green: 0.722, blue: 0.651, alpha: 0.34)
        }
    }

    var solidUIColor: UIColor {
        switch self {
        case .yellow: return UIColor(red: 0.831, green: 0.541, blue: 0.231, alpha: 1) // #D48A3B
        case .blue: return UIColor(red: 0.290, green: 0.498, blue: 0.690, alpha: 1)   // #4A7FB0
        case .pink: return UIColor(red: 0.800, green: 0.471, blue: 0.361, alpha: 1)   // #CC785C
        case .green: return UIColor(red: 0.290, green: 0.643, blue: 0.573, alpha: 1)  // #4AA492
        }
    }

    var cssBackground: String {
        switch self {
        case .yellow: return "rgba(232, 165, 90, 0.34)"
        case .blue: return "rgba(78, 134, 184, 0.28)"
        case .pink: return "rgba(204, 120, 92, 0.30)"
        case .green: return "rgba(93, 184, 166, 0.30)"
        }
    }

    var cssUnderline: String {
        switch self {
        case .yellow: return "#D48A3B"
        case .blue: return "#4A7FB0"
        case .pink: return "#CC785C"
        case .green: return "#4AA492"
        }
    }
}

enum HighlightStyle: String, Codable, CaseIterable, Identifiable {
    case marker
    case underline

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .marker: return "荧光笔"
        case .underline: return "波浪线"
        }
    }

    var systemImage: String {
        switch self {
        case .marker: return "highlighter"
        case .underline: return "underline"
        }
    }
}

enum ReaderTheme: String, Codable, CaseIterable, Identifiable {
    case paper
    case ivory
    case sepia
    case green
    case sky
    case slate
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .paper: return "纯净白"
        case .ivory: return "奶油纸"
        case .sepia: return "羊皮纸"
        case .green: return "松烟绿"
        case .sky: return "海天青"
        case .slate: return "暖夜灰"
        case .dark: return "深夜黑"
        }
    }

    var backgroundHex: String {
        switch self {
        case .paper: return "#FFFFFF"
        case .ivory: return "#FAF9F5"
        case .sepia: return "#F5EEDB"
        case .green: return "#E1EDE2"
        case .sky: return "#E7F0F7"
        case .slate: return "#252320"
        case .dark: return "#181715"
        }
    }

    var textHex: String {
        switch self {
        case .paper: return "#222428"
        case .ivory: return "#252523"
        case .sepia: return "#3B3126"
        case .green: return "#233326"
        case .sky: return "#1E2D3B"
        case .slate: return "#DCD8CE"
        case .dark: return "#D4D0C7"
        }
    }

    var secondaryTextHex: String {
        switch self {
        case .paper: return "#858A94"
        case .ivory: return "#6C6A64"
        case .sepia: return "#8C7D68"
        case .green: return "#5F7865"
        case .sky: return "#5E7488"
        case .slate: return "#9E9A92"
        case .dark: return "#8E8B82"
        }
    }

    var backgroundColor: Color {
        switch self {
        case .paper: return Color(red: 1.0, green: 1.0, blue: 1.0)
        case .ivory: return Color(red: 0.980, green: 0.976, blue: 0.961)
        case .sepia: return Color(red: 0.961, green: 0.933, blue: 0.859)
        case .green: return Color(red: 0.882, green: 0.929, blue: 0.886)
        case .sky: return Color(red: 0.906, green: 0.941, blue: 0.969)
        case .slate: return Color(red: 0.145, green: 0.137, blue: 0.125)
        case .dark: return Color(red: 0.094, green: 0.090, blue: 0.082)
        }
    }

    var chromeBackgroundColor: Color {
        switch self {
        case .paper: return Color(red: 0.975, green: 0.978, blue: 0.985)
        case .ivory: return Color(red: 0.961, green: 0.941, blue: 0.910)
        case .sepia: return Color(red: 0.932, green: 0.898, blue: 0.812)
        case .green: return Color(red: 0.838, green: 0.898, blue: 0.842)
        case .sky: return Color(red: 0.862, green: 0.908, blue: 0.945)
        case .slate: return Color(red: 0.122, green: 0.118, blue: 0.106)
        case .dark: return Color(red: 0.122, green: 0.118, blue: 0.106)
        }
    }

    var textColor: Color {
        switch self {
        case .paper: return Color(red: 0.133, green: 0.141, blue: 0.157)
        case .ivory: return Color(red: 0.145, green: 0.145, blue: 0.137)
        case .sepia: return Color(red: 0.231, green: 0.192, blue: 0.149)
        case .green: return Color(red: 0.137, green: 0.200, blue: 0.149)
        case .sky: return Color(red: 0.118, green: 0.176, blue: 0.231)
        case .slate: return Color(red: 0.863, green: 0.847, blue: 0.808)
        case .dark: return Color(red: 0.831, green: 0.816, blue: 0.780)
        }
    }

    var pullBookmarkHeaderColor: Color {
        switch self {
        case .paper: return Color(red: 0.56, green: 0.58, blue: 0.62)
        case .ivory: return Color(red: 0.56, green: 0.54, blue: 0.50)
        case .sepia: return Color(red: 0.60, green: 0.58, blue: 0.53)
        case .green: return Color(red: 0.45, green: 0.54, blue: 0.47)
        case .sky: return Color(red: 0.46, green: 0.54, blue: 0.62)
        case .slate: return Color(red: 0.23, green: 0.22, blue: 0.20)
        case .dark: return Color(red: 0.16, green: 0.15, blue: 0.14)
        }
    }

    var isDark: Bool { self == .dark || self == .slate }
}

enum ReaderFontFamily: String, Codable, CaseIterable, Identifiable {
    case system
    case songti
    case kaiti

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system: return "系统黑体"
        case .songti: return "宋体"
        case .kaiti: return "楷体"
        }
    }

    var cssValue: String {
        switch self {
        case .system:
            return "-apple-system, 'PingFang SC', 'Hiragino Sans GB', sans-serif"
        case .songti:
            return "'Songti SC', 'STSong', 'Noto Serif SC', Georgia, serif"
        case .kaiti:
            return "'Kaiti SC', 'STKaiti', 'BiauKai', Georgia, serif"
        }
    }
}

enum PageTurnMode: String, Codable, CaseIterable, Identifiable {
    case paginated
    case scroll

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .paginated: return "左右翻页"
        case .scroll: return "上下滚动"
        }
    }

    var systemImage: String {
        switch self {
        case .paginated: return "book.pages"
        case .scroll: return "scroll"
        }
    }
}

struct TOCItem: Identifiable, Hashable {
    let id: String
    let title: String
    let chapterIndex: Int
    let anchor: String?
    let level: Int

    init(
        id: String = UUID().uuidString,
        title: String,
        chapterIndex: Int,
        anchor: String? = nil,
        level: Int = 0
    ) {
        self.id = id
        self.title = title
        self.chapterIndex = chapterIndex
        self.anchor = anchor
        self.level = level
    }
}

struct PendingTextSelection: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let chapterIndex: Int
    let chapterTitle: String
    let startOffset: Int
    let endOffset: Int
    let pdfRectsJSON: String?
}
