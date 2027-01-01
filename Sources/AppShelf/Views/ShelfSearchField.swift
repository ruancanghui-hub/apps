import SwiftUI

/// Toolbar text fields can live in a different focus scope from the grid.
/// Scope the first-responder request to this particular window and field.
struct ShelfSearchField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    let focusRequest: Int
    var focusChanged: (Bool) -> Void = { _ in }
    var move: ((Int) -> Void)?
    var cancel: (() -> Void)?
    let submit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.usesSingleLineMode = true
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.owner = self
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
        if coordinator.request != focusRequest {
            coordinator.request = focusRequest
            DispatchQueue.main.async { [weak field] in
                guard let field, let window = field.window, window.makeFirstResponder(field) else { return }
                field.selectText(nil)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var owner: ShelfSearchField
        var request = 0
        init(_ owner: ShelfSearchField) { self.owner = owner }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { owner.text = field.stringValue }
        }
        func controlTextDidBeginEditing(_ notification: Notification) { owner.focusChanged(true) }
        func controlTextDidEndEditing(_ notification: Notification) { owner.focusChanged(false) }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch command {
            case #selector(NSResponder.insertNewline(_:)): owner.submit()
            case #selector(NSResponder.cancelOperation(_:)):
                guard let cancel = owner.cancel else { return false }
                cancel()
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
                guard let move = owner.move else { return false }
                move(command == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
            default: return false
            }
            return true
        }
    }
}
