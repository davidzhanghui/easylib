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
        case .epub: return Color(red: 0.11, green: 0.53, blue: 0.96)
        case .pdf: return Color(red: 0.88, green: 0.30, blue: 0.25)
        case .txt: return Color(red: 0.22, green: 0.66, blue: 0.45)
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
        case .blue: return "微读蓝"
        case .pink: return "珊瑚粉"
        case .green: return "青绿"
        }
    }

    var swiftUIColor: Color {
        switch self {
        case .yellow: return Color(red: 0.98, green: 0.78, blue: 0.24)
        case .blue: return Color(red: 0.24, green: 0.62, blue: 0.98)
        case .pink: return Color(red: 0.95, green: 0.44, blue: 0.52)
        case .green: return Color(red: 0.32, green: 0.77, blue: 0.52)
        }
    }

    var uiColor: UIColor {
        switch self {
        case .yellow: return UIColor(red: 0.98, green: 0.78, blue: 0.24, alpha: 0.42)
        case .blue: return UIColor(red: 0.24, green: 0.62, blue: 0.98, alpha: 0.36)
        case .pink: return UIColor(red: 0.95, green: 0.44, blue: 0.52, alpha: 0.36)
        case .green: return UIColor(red: 0.32, green: 0.77, blue: 0.52, alpha: 0.36)
        }
    }

    var solidUIColor: UIColor {
        switch self {
        case .yellow: return UIColor(red: 0.92, green: 0.68, blue: 0.10, alpha: 1)
        case .blue: return UIColor(red: 0.16, green: 0.55, blue: 0.95, alpha: 1)
        case .pink: return UIColor(red: 0.90, green: 0.35, blue: 0.44, alpha: 1)
        case .green: return UIColor(red: 0.22, green: 0.68, blue: 0.44, alpha: 1)
        }
    }

    var cssBackground: String {
        switch self {
        case .yellow: return "rgba(255, 212, 71, 0.38)"
        case .blue: return "rgba(66, 165, 245, 0.30)"
        case .pink: return "rgba(244, 114, 134, 0.30)"
        case .green: return "rgba(82, 196, 132, 0.30)"
        }
    }

    var cssUnderline: String {
        switch self {
        case .yellow: return "#E5A50A"
        case .blue: return "#1B87F5"
        case .pink: return "#E8566D"
        case .green: return "#2EA866"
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
        case .ivory: return "象牙纸"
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
        case .ivory: return "#FAF8F3"
        case .sepia: return "#F5EEDB"
        case .green: return "#E1EDE2"
        case .sky: return "#E7F0F7"
        case .slate: return "#272A2E"
        case .dark: return "#121315"
        }
    }

    var textHex: String {
        switch self {
        case .paper: return "#222428"
        case .ivory: return "#2D2924"
        case .sepia: return "#3B3126"
        case .green: return "#233326"
        case .sky: return "#1E2D3B"
        case .slate: return "#CFD3DA"
        case .dark: return "#BFC4CC"
        }
    }

    var secondaryTextHex: String {
        switch self {
        case .paper: return "#858A94"
        case .ivory: return "#8D8578"
        case .sepia: return "#8C7D68"
        case .green: return "#5F7865"
        case .sky: return "#5E7488"
        case .slate: return "#858B96"
        case .dark: return "#6E747E"
        }
    }

    var backgroundColor: Color {
        switch self {
        case .paper: return Color(red: 1.0, green: 1.0, blue: 1.0)
        case .ivory: return Color(red: 0.980, green: 0.973, blue: 0.953)
        case .sepia: return Color(red: 0.961, green: 0.933, blue: 0.859)
        case .green: return Color(red: 0.882, green: 0.929, blue: 0.886)
        case .sky: return Color(red: 0.906, green: 0.941, blue: 0.969)
        case .slate: return Color(red: 0.153, green: 0.165, blue: 0.180)
        case .dark: return Color(red: 0.071, green: 0.075, blue: 0.082)
        }
    }

    var chromeBackgroundColor: Color {
        switch self {
        case .paper: return Color(red: 0.975, green: 0.978, blue: 0.985)
        case .ivory: return Color(red: 0.955, green: 0.945, blue: 0.918)
        case .sepia: return Color(red: 0.932, green: 0.898, blue: 0.812)
        case .green: return Color(red: 0.838, green: 0.898, blue: 0.842)
        case .sky: return Color(red: 0.862, green: 0.908, blue: 0.945)
        case .slate: return Color(red: 0.185, green: 0.198, blue: 0.218)
        case .dark: return Color(red: 0.110, green: 0.115, blue: 0.125)
        }
    }

    var textColor: Color {
        switch self {
        case .paper: return Color(red: 0.133, green: 0.141, blue: 0.157)
        case .ivory: return Color(red: 0.176, green: 0.161, blue: 0.141)
        case .sepia: return Color(red: 0.231, green: 0.192, blue: 0.149)
        case .green: return Color(red: 0.137, green: 0.200, blue: 0.149)
        case .sky: return Color(red: 0.118, green: 0.176, blue: 0.231)
        case .slate: return Color(red: 0.812, green: 0.827, blue: 0.855)
        case .dark: return Color(red: 0.749, green: 0.769, blue: 0.800)
        }
    }

    var pullBookmarkHeaderColor: Color {
        switch self {
        case .paper: return Color(red: 0.56, green: 0.58, blue: 0.62)
        case .ivory: return Color(red: 0.60, green: 0.58, blue: 0.54)
        case .sepia: return Color(red: 0.60, green: 0.58, blue: 0.53)
        case .green: return Color(red: 0.45, green: 0.54, blue: 0.47)
        case .sky: return Color(red: 0.46, green: 0.54, blue: 0.62)
        case .slate: return Color(red: 0.24, green: 0.26, blue: 0.29)
        case .dark: return Color(red: 0.16, green: 0.17, blue: 0.19)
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
