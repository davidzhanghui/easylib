import SwiftUI
import UIKit

// MARK: - 单行输入框（支持长文本横向滚动与光标可见）

/// 系统 `TextField` 在单行长文本场景下的两个问题：
/// 1. 左右拖动不能滚动以定位内容；
/// 2. 光标/选区变化后不会把对应位置滚回可视区域。
///
/// 该组件用 `UITextField` 封装，显式接管横向滚动：
/// - 横向拖动直接驱动文本偏移；
/// - 文本或光标变化时自动把光标滚动到可视区域。
struct ScrollableTextField: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var font: UIFont = .preferredFont(forTextStyle: .body)
    var textColor: UIColor = .label
    var placeholderColor: UIColor = .placeholderText
    var textAlignment: NSTextAlignment = .natural
    var keyboardType: UIKeyboardType = .default
    var isSecure: Bool = false
    var returnKeyType: UIReturnKeyType = .default
    var onCommit: (() -> Void)? = nil

    func makeUIView(context: Context) -> ScrollableUITextField {
        let field = ScrollableUITextField()
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: ScrollableUITextField, context: Context) {
        context.coordinator.parent = self

        field.font = font
        field.textColor = textColor
        field.textAlignment = textAlignment
        field.keyboardType = keyboardType
        field.isSecureTextEntry = isSecure
        field.returnKeyType = returnKeyType
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: placeholderColor,
                .font: font
            ]
        )

        if field.text != text {
            field.text = text
            // 程序化更新文本后重新校正可视区域
            field.scrollCaretToVisible()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: ScrollableTextField

        init(parent: ScrollableTextField) {
            self.parent = parent
        }

        @objc func editingChanged(_ field: UITextField) {
            parent.text = field.text ?? ""
            (field as? ScrollableUITextField)?.scrollCaretToVisible()
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            DispatchQueue.main.async {
                (textField as? ScrollableUITextField)?.scrollCaretToVisible()
            }
        }

        func textFieldDidChangeSelection(_ textField: UITextField) {
            (textField as? ScrollableUITextField)?.scrollCaretToVisible()
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onCommit?()
            return true
        }
    }
}

// MARK: - 支持横向拖动滚动的 UITextField

/// 在 `UITextField` 之上补充两项能力：
/// - 横向拖动直接滚动文本（系统默认只在光标移动时被动滚动）；
/// - 主动把光标滚动进可视区域。
final class ScrollableUITextField: UITextField {
    private lazy var scrollPan: UIPanGestureRecognizer = {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleScrollPan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        pan.cancelsTouchesInView = false
        return pan
    }()

    private var panStartOffsetX: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        addGestureRecognizer(scrollPan)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        addGestureRecognizer(scrollPan)
    }

    /// 内部承载文本偏移的滚动视图（TextKit2 的 UIFieldEditor）
    private var fieldEditor: UIScrollView? {
        func walk(_ view: UIView, depth: Int) -> UIScrollView? {
            guard depth >= 0 else { return nil }
            for sub in view.subviews {
                if String(describing: type(of: sub)).contains("FieldEditor"),
                   let editor = sub as? UIScrollView {
                    return editor
                }
                if let found = walk(sub, depth: depth - 1) { return found }
            }
            return nil
        }
        return walk(self, depth: 4)
    }

    private var maxOffsetX: CGFloat {
        guard let editor = fieldEditor else { return 0 }
        return max(0, editor.contentSize.width - editor.bounds.width)
    }

    // MARK: 横向拖动

    @objc private func handleScrollPan(_ gesture: UIPanGestureRecognizer) {
        guard let editor = fieldEditor else { return }
        let limit = maxOffsetX
        guard limit > 0.5 else { return }

        switch gesture.state {
        case .began:
            panStartOffsetX = editor.contentOffset.x
            if isFirstResponder { _ = becomeFirstResponder() }

        case .changed:
            let translation = gesture.translation(in: self).x
            // 手指右移 = 查看左侧内容 = 偏移减小
            let target = panStartOffsetX - translation
            let clamped = min(max(0, target), limit)
            editor.setContentOffset(CGPoint(x: clamped, y: 0), animated: false)

        case .ended, .cancelled, .failed:
            panStartOffsetX = editor.contentOffset.x

        default:
            break
        }
    }

    // MARK: 光标可见

    /// 把当前光标位置滚动到可视区域内。
    func scrollCaretToVisible(animated: Bool = false) {
        guard let editor = fieldEditor else { return }
        let limit = maxOffsetX
        guard limit > 0.5 else {
            if editor.contentOffset.x != 0 {
                editor.setContentOffset(.zero, animated: animated)
            }
            return
        }
        guard let selection = selectedTextRange else { return }

        let caretRectInSelf = firstRect(for: selection)
        guard !caretRectInSelf.isNull, !caretRectInSelf.isInfinite else { return }

        let selfFrameInScreen = convert(bounds, to: nil)
        let editorOriginInSelf = editor.convert(editor.bounds, to: self)
        // 光标相对编辑区可视窗口左边缘的 x
        let caretXInEditorViewport = (caretRectInSelf.minX - selfFrameInScreen.minX) - editorOriginInSelf.minX

        let viewportWidth = editor.bounds.width
        let current = editor.contentOffset.x
        let padding: CGFloat = 10

        var target = current
        if caretXInEditorViewport < padding {
            target = current + caretXInEditorViewport - padding
        } else if caretXInEditorViewport > viewportWidth - padding {
            target = current + caretXInEditorViewport - viewportWidth + padding
        }

        target = min(max(0, target), limit)
        if abs(target - current) > 0.5 {
            editor.setContentOffset(CGPoint(x: target, y: 0), animated: animated)
        }
    }
}

// MARK: - UIGestureRecognizerDelegate

extension ScrollableUITextField: UIGestureRecognizerDelegate {
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === scrollPan else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        guard maxOffsetX > 0.5 else { return false }
        // 仅在明显横向拖动时接管，避免干扰点按定位光标与竖向滚动
        let velocity = scrollPan.velocity(in: self)
        return abs(velocity.x) > abs(velocity.y) * 1.2
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // 与系统文本选择/滚动识别器共存
        true
    }
}
