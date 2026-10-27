import AppKit
import SwiftUI

/// The draft belongs to the coordinator. This view owns only text layout and
/// composition state; it never acquires first responder on an incoming question.
struct NativeQuestionTextEditor: View {
    @Binding var text: String
    var focusRequestID: Binding<UUID?> = .constant(nil)
    var isEditable = true
    var submissionEnabled = false
    var shortcutEnabled = false
    let accessibilityLabel: String
    let accessibilityHelp: String
    var onCompositionChange: (Bool) -> Void = { _ in }
    let onSubmit: () -> Void

    @State private var height = NativeQuestionNSTextView.minimumEditorHeight
    @State private var hasFocus = false
    @Environment(\.islandExpandedTextSize) private var textSize

    var body: some View {
        NativeQuestionTextEditorRepresentable(
            text: $text,
            focusRequestID: focusRequestID,
            pointSize: textSize.editorPointSize,
            isEditable: isEditable,
            submissionEnabled: submissionEnabled,
            shortcutEnabled: shortcutEnabled,
            accessibilityLabel: accessibilityLabel,
            accessibilityHelp: accessibilityHelp,
            onHeightChange: { height = $0 },
            onFocusChange: { hasFocus = $0 },
            onCompositionChange: onCompositionChange,
            onSubmit: onSubmit
        )
        .frame(height: height)
        .background(Palette.islandWell)
        .clipShape(RoundedRectangle(cornerRadius: NotchMetrics.panelWellRadius))
        .overlay {
            RoundedRectangle(cornerRadius: NotchMetrics.panelWellRadius)
                .strokeBorder(
                    hasFocus ? Palette.stateWaiting : Palette.hairline,
                    lineWidth: hasFocus ? 1.5 : 1
                )
        }
    }
}

private struct NativeQuestionTextEditorRepresentable: NSViewRepresentable {
    @Binding var text: String
    @Binding var focusRequestID: UUID?
    let pointSize: CGFloat
    let isEditable: Bool
    let submissionEnabled: Bool
    let shortcutEnabled: Bool
    let accessibilityLabel: String
    let accessibilityHelp: String
    let onHeightChange: (CGFloat) -> Void
    let onFocusChange: (Bool) -> Void
    let onCompositionChange: (Bool) -> Void
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .none
        let editor = NativeQuestionNSTextView()
        editor.isRichText = false
        editor.importsGraphics = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.font = .systemFont(ofSize: pointSize)
        editor.textColor = NSColor(srgbRed: 0.96, green: 0.95, blue: 0.91, alpha: 1)
        editor.insertionPointColor = editor.textColor ?? .white
        editor.textContainerInset = NSSize(width: 9, height: 7)
        editor.textContainer?.lineFragmentPadding = 0
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.minSize = .zero
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.delegate = context.coordinator
        scroll.documentView = editor
        context.coordinator.viewportRetention = NativeQuestionEditorViewportRetention(editor: editor, scrollView: scroll)
        updateNSView(scroll, context: context)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? NativeQuestionNSTextView else { return }
        context.coordinator.viewportRetention?.prepareForUpdate()
        // Preserve the text view and its IME/selection state when the user
        // changes reading size. Font changes never rewrite the answer draft.
        if !editor.hasMarkedText(), editor.font?.pointSize != pointSize {
            editor.font = .systemFont(ofSize: pointSize)
        }
        editor.isEditable = isEditable
        editor.isSelectable = true
        editor.submissionEnabled = submissionEnabled
        editor.shortcutEnabled = shortcutEnabled
        editor.onSubmit = onSubmit
        editor.onCompositionChange = onCompositionChange
        editor.onFocusChange = onFocusChange
        editor.setAccessibilityLabel(accessibilityLabel)
        editor.setAccessibilityHelp(accessibilityHelp)
        // Replacing marked text destroys the IME candidate session. Delegate
        // changes already carry its draft to the coordinator without rewriting it.
        if !editor.hasMarkedText(), editor.string != text {
            let selection = editor.selectedRange()
            editor.string = text
            let length = (text as NSString).length
            editor.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        }
        context.coordinator.publishHeight(editor)
        context.coordinator.focusIfRequested(editor, in: scroll)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.viewportRetention?.invalidate()
        coordinator.viewportRetention = nil
        guard let editor = scroll.documentView as? NativeQuestionNSTextView else { return }
        editor.delegate = nil
        editor.onSubmit = {}
        editor.onCompositionChange = { _ in }
        editor.onFocusChange = { _ in }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NativeQuestionTextEditorRepresentable
        var viewportRetention: NativeQuestionEditorViewportRetention?
        private var publishedHeight = NativeQuestionNSTextView.minimumEditorHeight
        private var scheduledFocusRequestID: UUID?
        init(_ parent: NativeQuestionTextEditorRepresentable) { self.parent = parent }

        func focusIfRequested(_ editor: NativeQuestionNSTextView, in scroll: NSScrollView) {
            guard let requestID = parent.focusRequestID, requestID != scheduledFocusRequestID else { return }
            scheduledFocusRequestID = requestID
            // A new editor joins its window after updateNSView. One deferred
            // attempt honors the click without retrying later and stealing focus.
            DispatchQueue.main.async { [weak self, weak editor, weak scroll] in
                guard let self, let editor, let scroll, self.viewportRetention != nil,
                      self.parent.focusRequestID == requestID else { return }
                self.parent.focusRequestID = nil
                guard self.parent.isEditable, editor.isEditable,
                      let window = scroll.window, window.isVisible, window.isKeyWindow,
                      !scroll.isHiddenOrHasHiddenAncestor else { return }
                window.contentView?.layoutSubtreeIfNeeded()
                guard self.parent.isEditable, window.isKeyWindow,
                      scroll.window === window, scroll.documentView === editor,
                      window.makeFirstResponder(editor) else { return }
                // Reveal the whole input in the surrounding reader, not only
                // the caret inside the editor's own scroll view.
                self.viewportRetention?.revealInput()
            }
        }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NativeQuestionNSTextView else { return }
            parent.text = editor.string
            publishHeight(editor)
        }

        func publishHeight(_ editor: NativeQuestionNSTextView) {
            guard let container = editor.textContainer, let layout = editor.layoutManager else { return }
            layout.ensureLayout(for: container)
            let measured = ceil(layout.usedRect(for: container).height + editor.textContainerInset.height * 2)
            let height = min(max(measured, NativeQuestionNSTextView.minimumEditorHeight), NativeQuestionNSTextView.maximumEditorHeight)
            guard height != publishedHeight else { return }
            publishedHeight = height
            let callback = parent.onHeightChange
            DispatchQueue.main.async { callback(height) }
        }
    }
}

/// Keep an already visible, focused input area in view when surrounding text
/// reflows. A scroll-origin change alone is reading intent, not a reveal request.
@MainActor
final class NativeQuestionEditorViewportRetention {
    private struct Viewport: Equatable {
        let clipID: ObjectIdentifier
        let documentID: ObjectIdentifier
        let documentBounds: NSRect
        let inputInDocument: NSRect
        let bounds: NSRect

        func hasSameLayout(as other: Self) -> Bool {
            clipID == other.clipID && documentID == other.documentID
                && documentBounds == other.documentBounds
                && inputInDocument == other.inputInDocument
                && bounds.size == other.bounds.size
        }
    }

    private struct Geometry {
        let viewports: [Viewport]
        let focused: Bool
        let visible: Bool
    }

    private weak var editor: NativeQuestionNSTextView?
    private weak var scrollView: NSScrollView?
    private let isFocused: (NativeQuestionNSTextView) -> Bool
    private var observers: [NSObjectProtocol] = []
    private var hierarchyIDs: [ObjectIdentifier] = []
    private var previous: Geometry?
    private var pendingReveal = false
    private var reconciliationQueued = false
    private var generation = 0
    private var invalidated = false
    private var reconciling = false
    private var liveScrolls: Set<ObjectIdentifier> = []

    init(editor: NativeQuestionNSTextView, scrollView: NSScrollView,
         isFocused: ((NativeQuestionNSTextView) -> Bool)? = nil) {
        self.editor = editor
        self.scrollView = scrollView
        self.isFocused = isFocused ?? { editor in
            guard let window = editor.window else { return false }
            return window.isKeyWindow && window.firstResponder === editor
        }
        editor.viewportRetention = self
        refreshHierarchy()
        previous = geometry()
    }

    /// Called before the representable changes font or draft layout. Ancestor
    /// notifications also cover a reflow that occurs before this update arrives.
    func prepareForUpdate() {
        guard !invalidated else { return }
        refreshHierarchy()
        geometryDidChange()
    }

    func focusDidChange(_ acceptedFocus: Bool? = nil) {
        guard !invalidated else { return }
        cancelPendingReveal()
        refreshHierarchy()
        previous = acceptedFocus == false ? nil : geometry()
        if acceptedFocus == true {
            // becomeFirstResponder returns before NSWindow has necessarily
            // installed the responder. Capture actual focus on the next turn.
            let focusGeneration = generation
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.invalidated, self.generation == focusGeneration else { return }
                self.previous = self.geometry()
            }
        }
    }

    func invalidate() {
        guard !invalidated else { return }
        invalidated = true
        cancelPendingReveal()
        removeObservers()
        previous = nil
        if editor?.viewportRetention === self { editor?.viewportRetention = nil }
        editor = nil
        scrollView = nil
    }

    /// Internal geometry seam; hidden-host tests can exercise native clips
    /// without treating an injected focus predicate as real key-window evidence.
    func reconcileGeometry() {
        guard !invalidated, !reconciling else { return }
        refreshHierarchy()
        geometryDidChange()
        guard pendingReveal, let editor,
              isFocused(editor), liveScrolls.isEmpty else { return }
        revealInput()
    }

    /// Also used once after an explicit edit click, including when nested
    /// readers initially clip the input. Passive updates retain the rules above.
    func revealInput() {
        guard !invalidated, !reconciling, let editor, let scrollView,
              isFocused(editor) else { return }
        refreshHierarchy()
        reconciling = true
        defer {
            reconciling = false
            previous = geometry()
        }
        // The callback runs outside SwiftUI's representable update. Flush the
        // pending ancestor layout before measuring a delta, never before caching
        // the previous visible geometry.
        editor.window?.contentView?.layoutSubtreeIfNeeded()
        cancelPendingReveal()
        guard editor.viewportRetention === self, isFocused(editor),
              scrollView.documentView === editor else { return }
        for clip in outerClips() {
            let target = clip.convert(scrollView.bounds, from: scrollView)
            let delta = Self.verticalAdjustment(target: target, viewport: clip.bounds)
            guard abs(delta) > 0.5 else { continue }
            var destination = clip.bounds
            destination.origin.y += delta
            let constrained = clip.constrainBoundsRect(destination)
            clip.scroll(to: constrained.origin)
            clip.enclosingScrollView?.reflectScrolledClipView(clip)
        }
    }

    static func verticalAdjustment(target: NSRect, viewport: NSRect) -> CGFloat {
        guard target.minY.isFinite, target.maxY.isFinite,
              viewport.minY.isFinite, viewport.maxY.isFinite,
              target.height > 0, viewport.height > 0,
              target.height <= viewport.height else { return 0 }
        if target.minY < viewport.minY { return target.minY - viewport.minY }
        if target.maxY > viewport.maxY { return target.maxY - viewport.maxY }
        return 0
    }

    private func outerClips() -> [NSClipView] {
        var result: [NSClipView] = []
        var ancestor = scrollView?.superview
        while let view = ancestor {
            if let clip = view as? NSClipView { result.append(clip) }
            ancestor = view.superview
        }
        return result
    }

    private func geometry() -> Geometry? {
        guard let editor, let scrollView, scrollView.documentView === editor else { return nil }
        let clips = outerClips()
        guard !clips.isEmpty else { return nil }
        var visibleInput = scrollView.bounds
        let viewports = clips.compactMap { clip -> Viewport? in
            guard let document = clip.documentView else { return nil }
            visibleInput = visibleInput.intersection(scrollView.convert(clip.bounds, from: clip))
            return Viewport(clipID: ObjectIdentifier(clip), documentID: ObjectIdentifier(document),
                            documentBounds: document.bounds,
                            inputInDocument: document.convert(scrollView.bounds, from: scrollView),
                            bounds: clip.bounds)
        }
        guard viewports.count == clips.count else { return nil }
        let visible = !scrollView.isHiddenOrHasHiddenAncestor && !visibleInput.isNull
            && visibleInput.width > 0 && visibleInput.height > 0
        return Geometry(viewports: viewports, focused: isFocused(editor), visible: visible)
    }

    private func geometryDidChange() {
        guard !invalidated, !reconciling else { return }
        guard let current = geometry() else {
            cancelPendingReveal()
            previous = nil
            return
        }
        defer { previous = current }
        guard let previous, previous.viewports.count == current.viewports.count,
              zip(previous.viewports, current.viewports).allSatisfy({
                  $0.clipID == $1.clipID && $0.documentID == $1.documentID
              }) else {
            cancelPendingReveal()
            return
        }
        guard current.focused, liveScrolls.isEmpty else {
            cancelPendingReveal()
            return
        }
        let layoutChanged = !zip(previous.viewports, current.viewports).allSatisfy {
            $0.hasSameLayout(as: $1)
        }
        let originChanged = zip(previous.viewports, current.viewports).contains {
            $0.bounds.origin != $1.bounds.origin
        }
        if originChanged && !layoutChanged {
            cancelPendingReveal()
        } else if layoutChanged {
            if previous.focused && previous.visible { pendingReveal = true }
            if pendingReveal { queueReconciliation() }
        }
    }

    private func queueReconciliation() {
        guard !reconciliationQueued else { return }
        reconciliationQueued = true
        let scheduledGeneration = generation
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.invalidated, self.generation == scheduledGeneration else { return }
            self.reconciliationQueued = false
            self.reconcileGeometry()
        }
    }

    private func cancelPendingReveal() {
        pendingReveal = false
        reconciliationQueued = false
        generation += 1
    }

    private func refreshHierarchy() {
        guard !invalidated, let scrollView else { return }
        var ancestors: [NSView] = [scrollView]
        var ancestor = scrollView.superview
        while let view = ancestor {
            ancestors.append(view)
            ancestor = view.superview
        }
        let ids = ancestors.map(ObjectIdentifier.init) + (scrollView.window.map { [ObjectIdentifier($0)] } ?? [])
        guard ids != hierarchyIDs else { return }
        cancelPendingReveal()
        removeObservers()
        hierarchyIDs = ids
        for view in ancestors {
            view.postsFrameChangedNotifications = true
            observe(NSView.frameDidChangeNotification, object: view) { $0.geometryDidChange() }
            if let clip = view as? NSClipView {
                clip.postsBoundsChangedNotifications = true
                observe(NSView.boundsDidChangeNotification, object: clip) { $0.geometryDidChange() }
                if let scroll = clip.enclosingScrollView {
                    let id = ObjectIdentifier(scroll)
                    observe(NSScrollView.willStartLiveScrollNotification, object: scroll) {
                        $0.liveScrolls.insert(id)
                        $0.cancelPendingReveal()
                        $0.previous = $0.geometry()
                    }
                    observe(NSScrollView.didEndLiveScrollNotification, object: scroll) {
                        $0.liveScrolls.remove(id)
                        $0.previous = $0.geometry()
                    }
                }
            }
        }
        if let window = scrollView.window {
            observe(NSWindow.didBecomeKeyNotification, object: window) { $0.focusDidChange() }
            observe(NSWindow.didResignKeyNotification, object: window) { $0.focusDidChange() }
        }
        previous = geometry()
    }

    private func observe(_ name: Notification.Name, object: AnyObject,
                         action: @escaping @MainActor (NativeQuestionEditorViewportRetention) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { action(self) }
            }
        })
    }

    private func removeObservers() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        hierarchyIDs.removeAll()
        liveScrolls.removeAll()
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}

/// Command Return is handled here, before a window key equivalent can bypass
/// marked-text checks. Ordinary Return remains native text editing/newline.
final class NativeQuestionNSTextView: NSTextView {
    static let minimumEditorHeight: CGFloat = 56
    static let maximumEditorHeight: CGFloat = 94
    var submissionEnabled = false
    var shortcutEnabled = false
    var onSubmit: () -> Void = {}
    var onCompositionChange: (Bool) -> Void = { _ in }
    var onFocusChange: (Bool) -> Void = { _ in }
    weak var viewportRetention: NativeQuestionEditorViewportRetention?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        viewportRetention?.prepareForUpdate()
    }

    static func isSubmitShortcut(_ event: NSEvent) -> Bool {
        (event.keyCode == 36 || event.keyCode == 76)
            && event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard shortcutEnabled, Self.isSubmitShortcut(event) else {
            return super.performKeyEquivalent(with: event)
        }
        // AppKit can search every editor in the window for a key equivalent.
        // Only the focused editor may consume this command, including when
        // its answer cannot yet be submitted.
        guard window?.firstResponder === self else { return false }
        handleSubmit(event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        if shortcutEnabled, Self.isSubmitShortcut(event) {
            handleSubmit(event)
        } else {
            super.keyDown(with: event)
        }
    }

    private func handleSubmit(_ event: NSEvent) {
        guard window?.firstResponder === self,
              !hasMarkedText(), !event.isARepeat, submissionEnabled, isEditable else { return }
        onSubmit()
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onCompositionChange(hasMarkedText())
    }

    override func unmarkText() {
        super.unmarkText()
        onCompositionChange(false)
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        super.insertText(insertString, replacementRange: replacementRange)
        // Committing an IME candidate can clear marked text through insertText
        // without invoking our unmarkText override.
        onCompositionChange(hasMarkedText())
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            viewportRetention?.focusDidChange(true)
            onFocusChange(true)
        }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted {
            viewportRetention?.focusDidChange(false)
            onFocusChange(false)
        }
        return accepted
    }
}

/// A local, key-window-only shortcut for the selected question surface.
/// Text views handle their own event so IME composition cannot be bypassed by
/// a SwiftUI Button keyboardShortcut registered elsewhere in the window.
struct NativeQuestionKeyboardScope: NSViewRepresentable {
    let enabled: Bool
    let onSubmit: () -> Void

    func makeNSView(context: Context) -> NativeQuestionShortcutAnchor {
        NativeQuestionShortcutAnchor()
    }

    func updateNSView(_ view: NativeQuestionShortcutAnchor, context: Context) {
        view.enabled = enabled
        view.onSubmit = onSubmit
    }

    static func dismantleNSView(_ view: NativeQuestionShortcutAnchor, coordinator: ()) {
        view.stopMonitoring()
    }
}

final class NativeQuestionShortcutAnchor: NSView {
    var enabled = false
    var onSubmit: () -> Void = {}
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.enabled, let window = self.window,
                  window.isKeyWindow, event.window === window,
                  NativeQuestionNSTextView.isSubmitShortcut(event) else { return event }
            // Do not intercept typing in another field or claim the native
            // editor's command. Its marked-text guard runs in the responder.
            if window.firstResponder is NSTextView { return event }
            if !event.isARepeat { self.onSubmit() }
            return nil
        }
    }

    func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }
}
