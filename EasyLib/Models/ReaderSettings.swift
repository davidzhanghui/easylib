import Foundation
import Observation

@Observable
final class ReaderSettings {
    private enum Keys {
        static let theme = "easylib.reader.theme"
        static let fontSize = "easylib.reader.fontSize"
        static let lineHeight = "easylib.reader.lineHeight"
        static let fontFamily = "easylib.reader.fontFamily"
        static let pageTurnMode = "easylib.reader.pageTurnMode"
        static let pdfPageTurnMode = "easylib.reader.pdfPageTurnMode"
        static let articlePageTurnMode = "easylib.reader.articlePageTurnMode"
        static let horizontalMargin = "easylib.reader.horizontalMargin"
        static let isGridMode = "easylib.bookshelf.isGridMode"
        static let defaultHighlightStyle = "easylib.highlight.defaultStyle"
        static let wideScreenTwoColumn = "easylib.reader.wideScreenTwoColumn"
    }

    private let defaults: UserDefaults

    var theme: ReaderTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }

    var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: Keys.fontSize) }
    }

    var lineHeight: Double {
        didSet { defaults.set(lineHeight, forKey: Keys.lineHeight) }
    }

    var fontFamily: ReaderFontFamily {
        didSet { defaults.set(fontFamily.rawValue, forKey: Keys.fontFamily) }
    }

    var pageTurnMode: PageTurnMode {
        didSet { defaults.set(pageTurnMode.rawValue, forKey: Keys.pageTurnMode) }
    }

    var pdfPageTurnMode: PageTurnMode {
        didSet { defaults.set(pdfPageTurnMode.rawValue, forKey: Keys.pdfPageTurnMode) }
    }

    var articlePageTurnMode: PageTurnMode {
        didSet { defaults.set(articlePageTurnMode.rawValue, forKey: Keys.articlePageTurnMode) }
    }

    var horizontalMargin: Double {
        didSet { defaults.set(horizontalMargin, forKey: Keys.horizontalMargin) }
    }

    var isGridMode: Bool {
        didSet { defaults.set(isGridMode, forKey: Keys.isGridMode) }
    }

    var defaultHighlightStyle: HighlightStyle {
        didSet { defaults.set(defaultHighlightStyle.rawValue, forKey: Keys.defaultHighlightStyle) }
    }

    var wideScreenTwoColumn: Bool {
        didSet { defaults.set(wideScreenTwoColumn, forKey: Keys.wideScreenTwoColumn) }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.theme = ReaderTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .ivory
        let savedFontSize = defaults.double(forKey: Keys.fontSize)
        self.fontSize = savedFontSize > 0 ? savedFontSize : 18.0
        let savedLineHeight = defaults.double(forKey: Keys.lineHeight)
        self.lineHeight = savedLineHeight > 0 ? savedLineHeight : 1.75
        self.fontFamily = ReaderFontFamily(rawValue: defaults.string(forKey: Keys.fontFamily) ?? "") ?? .system
        self.pageTurnMode = PageTurnMode(rawValue: defaults.string(forKey: Keys.pageTurnMode) ?? "") ?? .paginated
        self.pdfPageTurnMode = PageTurnMode(rawValue: defaults.string(forKey: Keys.pdfPageTurnMode) ?? "") ?? .scroll
        self.articlePageTurnMode = PageTurnMode(rawValue: defaults.string(forKey: Keys.articlePageTurnMode) ?? "") ?? .scroll
        let savedMargin = defaults.double(forKey: Keys.horizontalMargin)
        self.horizontalMargin = savedMargin > 0 ? savedMargin : 22.0
        self.isGridMode = defaults.object(forKey: Keys.isGridMode) as? Bool ?? true
        self.defaultHighlightStyle = HighlightStyle(rawValue: defaults.string(forKey: Keys.defaultHighlightStyle) ?? "") ?? .underline
        self.wideScreenTwoColumn = defaults.object(forKey: Keys.wideScreenTwoColumn) as? Bool ?? true
    }

    func pageTurnMode(for format: BookFormat, isArticle: Bool) -> PageTurnMode {
        if format == .pdf {
            return pdfPageTurnMode
        }
        if isArticle {
            return articlePageTurnMode
        }
        return pageTurnMode
    }

    func setPageTurnMode(_ mode: PageTurnMode, for format: BookFormat, isArticle: Bool) {
        if format == .pdf {
            pdfPageTurnMode = mode
        } else if isArticle {
            articlePageTurnMode = mode
        } else {
            pageTurnMode = mode
        }
    }
}
