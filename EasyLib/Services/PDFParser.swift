import Foundation
import PDFKit
import UIKit

struct PDFMetadata {
    let title: String
    let author: String
    let pageCount: Int
    let coverImageData: Data?
}

enum PDFParser {
    static func extractMetadata(from url: URL) -> PDFMetadata {
        let fallbackTitle = url.deletingPathExtension().lastPathComponent
        guard let document = PDFDocument(url: url) else {
            return PDFMetadata(title: fallbackTitle, author: "未知作者", pageCount: 1, coverImageData: nil)
        }

        let attributes = document.documentAttributes ?? [:]
        let rawTitle = (attributes[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawAuthor = (attributes[PDFDocumentAttribute.authorAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let coverData: Data?
        if let firstPage = document.page(at: 0) {
            let image = firstPage.thumbnail(of: CGSize(width: 420, height: 600), for: .cropBox)
            coverData = image.jpegData(compressionQuality: 0.82)
        } else {
            coverData = nil
        }

        return PDFMetadata(
            title: rawTitle.isEmpty ? fallbackTitle : rawTitle,
            author: rawAuthor.isEmpty ? "未知作者" : rawAuthor,
            pageCount: max(document.pageCount, 1),
            coverImageData: coverData
        )
    }

    static func extractTOC(from document: PDFDocument) -> [TOCItem] {
        var result: [TOCItem] = []

        func walk(_ outline: PDFOutline, level: Int) {
            for idx in 0..<outline.numberOfChildren {
                guard let child = outline.child(at: idx) else { continue }
                let label = (child.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty,
                   let page = child.destination?.page {
                    let pageIndex = document.index(for: page)
                    if pageIndex != NSNotFound {
                        result.append(
                            TOCItem(
                                id: "pdf-\(result.count)-\(pageIndex)",
                                title: label,
                                chapterIndex: pageIndex,
                                anchor: nil,
                                level: level
                            )
                        )
                    }
                }
                walk(child, level: level + 1)
            }
        }

        if let root = document.outlineRoot {
            walk(root, level: 0)
        }

        if result.isEmpty && document.pageCount > 0 {
            result = (0..<document.pageCount).map { pageIndex in
                TOCItem(
                    id: "pdf-page-\(pageIndex)",
                    title: "第 \(pageIndex + 1) 页",
                    chapterIndex: pageIndex,
                    anchor: nil,
                    level: 0
                )
            }
        }

        return result
    }
}
