// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Common
import UIKit

@MainActor
public protocol AddressBarSuggestionNavigating: AnyObject {
    func moveAddressBarSuggestion(input: String)
}

/// Delegate for the text field events. Since LocationTextField owns the UITextFieldDelegate,
/// callers must use this instead.
@MainActor
protocol LocationTextFieldDelegate: AnyObject {
    func locationTextFieldDidEnterText(_ text: String)
    func locationTextFieldShouldReturn(_ textField: LocationTextField) -> Bool
    func locationTextFieldShouldClear() -> Bool
    func locationTextFieldDidBeginEditing(_ textField: UITextField)
    func locationTextFieldDidEndEditing()
    func locationTextFieldNeedsSearchReset()
    func locationTextFieldDidDisplayEditingAccessoryButton(_ button: UIButton, contextualHintType: String)
    func locationTextFieldDidHideEditingAccessoryButton()
}

final class LocationTextField: UITextField, UITextFieldDelegate, ThemeApplicable, Notifiable {
    private enum UX {
        static let editingAccessoryRightViewSize = CGSize(width: 44, height: 44)
        static let editingAccessoryContentInsets = NSDirectionalEdgeInsets(
            top: 12,
            leading: 12,
            bottom: 12,
            trailing: 12
        )
    }

    public var notificationCenter: NotificationProtocol = NotificationCenter.default

    private var tintedClearImage: UIImage?
    private var clearButtonTintColor: UIColor?

    weak var autocompleteDelegate: LocationTextFieldDelegate?

    private var isTextChangeNotificationPending = false

    // The last string used as a replacement in shouldChangeCharactersInRange.
    private var lastReplacement: String?
    private var hideCursor = false
    private var hasInlineSuggestion = false
    /// The whole suggestion whose untyped part is highlighted while `hasInlineSuggestion` is true.
    private var inlineSuggestion: String?
    private var isSettingMarkedText = false
    private var lastMarkedText = ""
    var clearButton: UIButton? {
        return value(forKey: "_clearButton") as? UIButton
    }

    private var editingAccessoryAction: ToolbarElement?
    private var showsAccessoryWhenUnfocused = false

    func setEditingAccessory(_ action: ToolbarElement?, showsWhenUnfocused: Bool) {
        editingAccessoryAction = action
        showsAccessoryWhenUnfocused = showsWhenUnfocused
        configureEditingAccessoryButton()
        updateRightView()
    }

    private lazy var editingAccessoryRightView: ToolbarButton = {
        let button = ToolbarButton()
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: UX.editingAccessoryRightViewSize.width),
            button.heightAnchor.constraint(equalToConstant: UX.editingAccessoryRightViewSize.height)
        ])
        return button
    }()

    // MARK: - Init
    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func commonInit() {
        addTarget(self, action: #selector(LocationTextField.textDidChange), for: .editingChanged)

        font = FXFontStyles.Regular.body.scaledFont()
        adjustsFontForContentSizeCategory = true
        clearButtonMode = .whileEditing
        keyboardType = .webSearch
        autocorrectionType = .no
        autocapitalizationType = .none
        smartQuotesType = .no
        smartDashesType = .no
        returnKeyType = .go
        tintAdjustmentMode = .normal
        delegate = self

        // Disable dragging urls on iPhones because it conflicts with editing the text
        if UIDevice.current.userInterfaceIdiom != .pad {
            textDragInteraction?.isEnabled = false
        }

        startObservingNotifications(
            withNotificationCenter: notificationCenter,
            forObserver: self,
            observing: [UITextInputMode.currentInputModeDidChangeNotification]
        )
    }

    weak var accessibilityActionsSource: AccessibilityActionsSource?

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            return accessibilityActionsSource?.accessibilityCustomActionsForView(self)
        }
        set {
            super.accessibilityCustomActions = newValue
        }
    }

    // MARK: - View setup
    override func layoutSubviews() {
        super.layoutSubviews()

        if tintedClearImage == nil {
            tintClearButton()
        }
    }

    private var suggestionNavigator: AddressBarSuggestionNavigating? {
        var responder = next
        while let current = responder {
            if let navigator = current as? AddressBarSuggestionNavigating { return navigator }
            responder = current.next
        }
        return nil
    }

    override var keyCommands: [UIKeyCommand]? {
        guard hasInlineSuggestion, markedTextRange != nil else { return super.keyCommands }
        let accept = UIKeyCommand(
            input: UIKeyCommand.inputRightArrow,
            modifierFlags: [],
            action: #selector(acceptInlineSuggestion)
        )
        accept.wantsPriorityOverSystemBehavior = true
        guard suggestionNavigator != nil else { return [accept] + (super.keyCommands ?? []) }
        let arrows = [UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow].map { input in
            let command = UIKeyCommand(input: input, modifierFlags: [], action: #selector(navigateInlineSuggestion(_:)))
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        return [accept] + arrows + (super.keyCommands ?? [])
    }

    @objc private func navigateInlineSuggestion(_ command: UIKeyCommand) {
        guard let input = command.input else { return }
        moveFromInlineSuggestion(input: input)
    }

    /// Commits the inline domain completion and leaves the caret at the end so the user can keep typing a path.
    @objc func acceptInlineSuggestion() {
        guard hasInlineSuggestion, markedTextRange != nil else { return }
        hasInlineSuggestion = false
        applyCompletion()
        forceResetCursor()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard hasInlineSuggestion, markedTextRange != nil,
              presses.count == 1, let key = presses.first?.key,
              key.modifierFlags.intersection([.command, .control, .alternate, .shift]).isEmpty else {
            super.pressesBegan(presses, with: event)
            return
        }
        let canNavigate = suggestionNavigator != nil
        switch key.keyCode {
        case .keyboardRightArrow: acceptInlineSuggestion()
        case .keyboardUpArrow where canNavigate: moveFromInlineSuggestion(input: UIKeyCommand.inputUpArrow)
        case .keyboardDownArrow where canNavigate: moveFromInlineSuggestion(input: UIKeyCommand.inputDownArrow)
        default: super.pressesBegan(presses, with: event)
        }
    }

    private func moveFromInlineSuggestion(input: String) {
        guard let navigator = suggestionNavigator else { return }
        removeCompletion()
        hasInlineSuggestion = false
        lastMarkedText = ""
        hideCursor = false
        forceResetCursor()
        navigator.moveAddressBarSuggestion(input: input)
    }

    override func deleteBackward() {
        lastMarkedText = ""
        lastReplacement = ""
        hideCursor = false

        guard let markedTextRange else {
            super.deleteBackward()
            return
        }

        let typedSelection = selectedTypedRange(before: markedTextRange)
        // If we have an active completion, delete it without deleting any user-typed characters
        // unless the selection also covers them.
        removeCompletion()
        hasInlineSuggestion = false
        if let typedSelection {
            text = (text as NSString?)?.replacingCharacters(in: typedSelection, with: "")
            sendActions(for: .editingChanged)
        }
        forceResetCursor()
    }

    override func selectAll(_ sender: Any?) {
        if markedTextRange != nil {
            hasInlineSuggestion = false
            applyCompletion()
        }
        super.selectAll(sender)
    }

    /// Typing the next characters of the inline suggestion keeps the rest of it highlighted
    /// instead of dropping it until the next lookup returns.
    override func insertText(_ text: String) {
        guard let suggestion = inlineSuggestionContinued(byTyping: text) else {
            super.insertText(text)
            return
        }

        lastReplacement = text
        let typedText = (textWithoutSuggestion() ?? "") + text
        unmarkText()
        self.text = typedText
        hasInlineSuggestion = false
        showInlineSuggestion(completing: suggestion)
        updateRightView()
        scheduleTextChangeNotification()
    }

    private func inlineSuggestionContinued(byTyping typed: String) -> String? {
        guard hasInlineSuggestion, !typed.isEmpty,
              let inlineSuggestion,
              let markedTextRange,
              let selectedTextRange,
              compare(selectedTextRange.start, to: markedTextRange.start) == .orderedSame,
              compare(markedTextRange.end, to: endOfDocument) == .orderedSame,
              let marked = text(in: markedTextRange),
              marked.range(of: typed, options: [.caseInsensitive, .anchored]) != nil
        else { return nil }
        return inlineSuggestion
    }

    private func selectedTypedRange(before markedTextRange: UITextRange) -> NSRange? {
        guard let selectedTextRange, !selectedTextRange.isEmpty else { return nil }
        let start = offset(from: beginningOfDocument, to: selectedTextRange.start)
        let typedEnd = offset(from: beginningOfDocument, to: markedTextRange.start)
        let end = min(offset(from: beginningOfDocument, to: selectedTextRange.end), typedEnd)
        guard start < end else { return nil }
        return NSRange(location: start, length: end - start)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEditing else { return }
        applyCompletion()
        super.touchesBegan(touches, with: event)
    }

    override public func caretRect(for position: UITextPosition) -> CGRect {
        return hideCursor ? CGRect.zero : super.caretRect(for: position)
    }

    override public func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        hasInlineSuggestion = false
        isSettingMarkedText = true
        lastMarkedText = markedText ?? ""
        removeCompletion()
        super.setMarkedText(markedText, selectedRange: selectedRange)
        isSettingMarkedText = false
    }

    /// Shows the part of `suggestion` after the typed text as a highlighted completion. A completion
    /// that is already shown is replaced, but marked text from an input method is left alone.
    func setAutocompleteSuggestion(_ suggestion: String?) {
        guard let suggestion, isEditing, markedTextRange == nil || hasInlineSuggestion else {
            cancelPendingCompletion()
            return
        }

        guard let remainder = remainder(of: suggestion, after: textWithoutSuggestion() ?? "") else {
            if markedTextRange == nil { cancelPendingCompletion() }
            return
        }

        if let markedTextRange, text(in: markedTextRange) == remainder {
            inlineSuggestion = suggestion
            return
        }
        showInlineSuggestion(completing: suggestion)
    }

    /// Highlights the part of `suggestion` after the typed text, or clears the highlight when the typed text
    /// does not lead into it. The keyboard can deliver queued keys while the highlight is being set, and those
    /// land in front of it without going through `insertText`, so the typed text is checked again afterwards.
    private func showInlineSuggestion(completing suggestion: String) {
        var typed = textWithoutSuggestion() ?? ""
        for _ in 0..<3 {
            guard let remainder = remainder(of: suggestion, after: typed) else {
                clearInlineSuggestion()
                return
            }

            removeCompletion()
            selectedTextRange = textRange(from: endOfDocument, to: endOfDocument)
            setMarkedText(remainder, selectedRange: NSRange())
            hasInlineSuggestion = true
            inlineSuggestion = suggestion
            hideCursor = true

            let typedNow = textWithoutSuggestion() ?? ""
            guard typedNow != typed else { return }
            typed = typedNow
            scheduleTextChangeNotification()
        }
    }

    private func remainder(of suggestion: String, after typed: String) -> String? {
        let typed = normalizeString(typed)
        guard !typed.isEmpty else { return suggestion.isEmpty ? nil : suggestion }
        guard let match = suggestion.range(of: typed, options: [.caseInsensitive, .anchored]),
              match.upperBound < suggestion.endIndex
        else { return nil }
        return String(suggestion[match.upperBound...])
    }

    private func clearInlineSuggestion() {
        removeCompletion()
        hasInlineSuggestion = false
        inlineSuggestion = nil
        lastMarkedText = ""
        hideCursor = false
        forceResetCursor()
    }

    /// Shows the remainder of the first candidate that extends the typed text as a highlighted completion,
    /// replacing any completion already shown. Clears the completion when no candidate matches.
    func setSuggestionPreview(_ candidates: [String]) {
        guard isEditing else { return }
        removeCompletion()
        hasInlineSuggestion = false
        lastMarkedText = ""
        hideCursor = false
        let typed = normalizeString(text ?? "")
        guard let suffix = InlineCompletion.suffix(completing: typed, from: candidates) else {
            forceResetCursor()
            return
        }
        showInlineSuggestion(completing: typed + suffix)
    }

    func handleInputModeDidChange() {
        guard !lastMarkedText.isEmpty, let currentText = text, currentText.hasSuffix(lastMarkedText) else { return }
        self.text = String(currentText.dropLast(lastMarkedText.count))
        hideCursor = true
        let wasInlineSuggestion = hasInlineSuggestion
        setMarkedText(lastMarkedText, selectedRange: NSRange())
        hasInlineSuggestion = wasInlineSuggestion
    }

    // MARK: - Notifiable
    func handleNotifications(_ notification: Notification) {
        guard notification.name == UITextInputMode.currentInputModeDidChangeNotification else { return }
        DispatchQueue.main.async { [weak self] in
            self?.handleInputModeDidChange()
        }
    }

    // MARK: - ThemeApplicable
    func applyTheme(theme: Theme) {
        let colors = theme.colors
        tintColor = colors.layerSelectedText
        clearButtonTintColor = colors.iconPrimary
        editingAccessoryRightView.applyTheme(theme: theme)
        markedTextStyle = [NSAttributedString.Key.backgroundColor: colors.layerAutofillText]

        // Force marked text to refresh with new style
        if let markedRange = markedTextRange,
           let markedText = text(in: markedRange) {
            let wasInlineSuggestion = hasInlineSuggestion
            setMarkedText(markedText, selectedRange: .init())
            hasInlineSuggestion = wasInlineSuggestion
        }
        tintClearButton()
    }

    // MARK: - Private
    private func cancelPendingCompletion() {
        hideCursor = false
        if markedTextRange == nil { lastMarkedText = "" }
    }

    @objc
    private func textDidChange() {
        // When marked text (autocomplete suggestion) is set this method is called
        // in this case we don't need to
        guard !isSettingMarkedText else { return }

        if hasInlineSuggestion, let markedTextRange, let inlineSuggestion {
            // A key landed in front of the highlighted suggestion instead of replacing it.
            if remainder(of: inlineSuggestion, after: textWithoutSuggestion() ?? "") != text(in: markedTextRange) {
                showInlineSuggestion(completing: inlineSuggestion)
                scheduleTextChangeNotification()
            }
            updateRightView()
            return
        }

        hideCursor = markedTextRange != nil

        let isKeyboardReplacingText = lastReplacement != nil
        if isKeyboardReplacingText, markedTextRange == nil {
            scheduleTextChangeNotification()
        } else {
            hideCursor = false
        }
        updateRightView()
    }

    /// Reports the typed text on the next run loop turn, outside UIKit's text input callbacks,
    /// coalescing changes made in the same turn.
    private func scheduleTextChangeNotification() {
        guard !isTextChangeNotificationPending else { return }
        isTextChangeNotificationPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            isTextChangeNotificationPending = false
            guard isEditing else { return }
            autocompleteDelegate?.locationTextFieldDidEnterText(normalizeString(textWithoutSuggestion() ?? ""))
        }
    }

    private func configureEditingAccessoryButton() {
        guard let editingAccessoryAction, editingAccessoryAction.iconName != nil else { return }

        editingAccessoryRightView.configure(element: editingAccessoryAction)
        var configuration = editingAccessoryRightView.configuration
        configuration?.contentInsets = UX.editingAccessoryContentInsets
        editingAccessoryRightView.configuration = configuration
    }

    private func updateRightView() {
        let textIsEmpty = textWithoutSuggestion()?.isEmpty ?? true
        let showsAccessory = isEditing || showsAccessoryWhenUnfocused
        let shouldShowEditingAccessory = editingAccessoryAction?.iconName != nil && textIsEmpty && showsAccessory
        let wasShowingEditingAccessory = rightView != nil && rightView === editingAccessoryRightView

        if shouldShowEditingAccessory {
            rightView = editingAccessoryRightView
            rightViewMode = showsAccessoryWhenUnfocused ? .always : .whileEditing
            clearButtonMode = .never

            if !wasShowingEditingAccessory,
               let contextualHintType = editingAccessoryAction?.contextualHintType {
                autocompleteDelegate?.locationTextFieldDidDisplayEditingAccessoryButton(
                    editingAccessoryRightView,
                    contextualHintType: contextualHintType
                )
            }
        } else {
            rightView = nil
            rightViewMode = .never
            clearButtonMode = .whileEditing
            if wasShowingEditingAccessory {
                autocompleteDelegate?.locationTextFieldDidHideEditingAccessoryButton()
            }
        }
    }

    /// Commits the completion by setting the text and removing the highlight.
    private func applyCompletion() {
        // Clear the current completion, then set the text without the attributed style.
        lastMarkedText = ""
        let text = (self.text ?? "")
        let didRemoveCompletion = removeCompletion()
        self.text = text
        hideCursor = false

        // Move the cursor to the end of the completion.
        if didRemoveCompletion {
            selectedTextRange = textRange(from: endOfDocument, to: endOfDocument)
        }
    }

    /// Removes the autocomplete-highlighted. Returns true if a completion was actually removed
    @objc
    @discardableResult
    private func removeCompletion() -> Bool {
        guard markedTextRange != nil else { return false }

        text = textWithoutSuggestion()
        return true
    }

    private func textWithoutSuggestion() -> String? {
        guard let markedTextRange else { return text }

        let location = offset(from: beginningOfDocument, to: markedTextRange.start)
        let length = offset(from: markedTextRange.start, to: markedTextRange.end)
        let range = NSRange(location: location, length: length)
        return (text as NSString?)?.replacingCharacters(in: range, with: "")
    }

    @objc
    private func clear() {
        text = ""
        removeCompletion()
        updateRightView()
        autocompleteDelegate?.locationTextFieldDidEnterText("")
    }

    private func normalizeString(_ string: String) -> String {
        return string.lowercased().stringByTrimmingLeadingCharactersInSet(CharacterSet.whitespaces)
    }

    // Reset the cursor to the end of the text field.
    // This forces `caretRect(for position: UITextPosition)` to be called which will decide if we should show the cursor
    // This exists because `caretRect(for position: UITextPosition)` is not called after we apply an autocompletion.
    private func forceResetCursor() {
        selectedTextRange = nil
        selectedTextRange = textRange(from: endOfDocument, to: endOfDocument)
    }

    private func tintClearButton() {
        // Since we're unable to change the tint color of the clear image, we need to use KVO to
        // find the clear button, and tint it ourselves.
        // https://stackoverflow.com/questions/27944781/how-to-change-the-tint-color-of-the-clear-button-on-a-uitextfield
        guard let image = UIImage(named: StandardImageIdentifiers.Large.crossCircleFill),
              let clearButtonTintColor,
              let clearButton = value(forKey: "_clearButton") as? UIButton
        else { return }

        tintedClearImage = image.withTintColor(clearButtonTintColor)
        clearButton.setImage(tintedClearImage, for: [])
    }

    // MARK: - UITextFieldDelegate
    public func textFieldDidBeginEditing(_ textField: UITextField) {
        updateRightView()
        autocompleteDelegate?.locationTextFieldDidBeginEditing(self)
    }

    func textFieldShouldEndEditing(_ textField: UITextField) -> Bool {
        applyCompletion()
        return true
    }

    public func textFieldDidEndEditing(_ textField: UITextField) {
        lastReplacement = nil
        textField.selectedTextRange = nil
        updateRightView()
        autocompleteDelegate?.locationTextFieldDidEndEditing()
    }

    // `shouldChangeCharactersInRange` is called before the text changes, and textDidChange is called after.
    // Since the text has changed, remove the completion here, and textDidChange will fire the callback to
    // get the new autocompletion.
    func textField(
        _ textField: UITextField,
        shouldChangeCharactersIn range: NSRange,
        replacementString string: String
    ) -> Bool {
        // This happens when you begin typing overtop the old highlighted
        // text immediately after focusing the text field. We need to trigger
        // a `didEnterText` that looks like a `clear()` so that the SearchLoader
        // can reset itself since it will only lookup results if the new text is
        // longer than the previous text.
        if lastReplacement == nil {
            autocompleteDelegate?.locationTextFieldNeedsSearchReset()
        }

        lastReplacement = string
        return true
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        applyCompletion()
        return autocompleteDelegate?.locationTextFieldShouldReturn(self) ?? true
    }

    func textFieldShouldClear(_ textField: UITextField) -> Bool {
        text = ""
        removeCompletion()
        updateRightView()
        return autocompleteDelegate?.locationTextFieldShouldClear() ?? true
    }
}
