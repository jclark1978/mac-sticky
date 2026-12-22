// Peel: sticky notes you pull out of the menu bar.
import AppKit
import ServiceManagement

// MARK: - Model

struct Note: Codable {
    var id = UUID()
    var text = ""
    var color = 0
    var x = 0.0
    var y = 0.0
    var width = 230.0
    var height = 220.0
    var fontSize = 16.0
    var inFront = true

    var frame: NSRect {
        get { NSRect(x: x, y: y, width: width, height: height) }
        set {
            x = Double(newValue.origin.x)
            y = Double(newValue.origin.y)
            width = Double(newValue.size.width)
            height = Double(newValue.size.height)
        }
    }
}

struct SavedState: Codable {
    var notes: [Note] = []
    var closed: [Note] = []
}

struct Paper {
    let name: String
    let color: NSColor

    init(_ name: String, _ r: Int, _ g: Int, _ b: Int) {
        self.name = name
        self.color = NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }

    static let all: [Paper] = [
        Paper("Yellow", 255, 233, 112),
        Paper("Pink", 255, 179, 199),
        Paper("Blue", 169, 221, 247),
        Paper("Green", 197, 235, 160),
        Paper("Orange", 255, 201, 138),
        Paper("Purple", 217, 194, 245),
    ]

    static func at(_ index: Int) -> Paper {
        all.indices.contains(index) ? all[index] : all[0]
    }

    static let ink = NSColor(srgbRed: 0.17, green: 0.15, blue: 0.12, alpha: 1)
}

func noteFont(_ size: Double) -> NSFont {
    NSFont(name: "Noteworthy-Light", size: CGFloat(size)) ?? NSFont.systemFont(ofSize: CGFloat(size))
}

// MARK: - Pull gesture

/// Follows the mouse from button-down to button-up by polling the hardware state.
/// Polling keeps working after the pad closes or the pointer leaves the menu bar.
@MainActor
final class PullGesture: NSObject {
    private var timer: Timer?
    private var start = NSPoint.zero
    private var held: NoteWindow?
    private var makeNote: (() -> NoteWindow)?
    private var onClick: (() -> Void)?

    func begin(makeNote: @escaping () -> NoteWindow, onClick: @escaping () -> Void) {
        guard timer == nil else { return }
        self.makeNote = makeNote
        self.onClick = onClick
        start = NSEvent.mouseLocation
        let t = Timer(timeInterval: 1.0 / 120.0, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @objc private func tick() {
        let mouse = NSEvent.mouseLocation
        let isDown = (NSEvent.pressedMouseButtons & 1) != 0

        if held == nil, hypot(mouse.x - start.x, mouse.y - start.y) > 8 {
            held = makeNote?()
        }
        if let note = held {
            note.carry(to: mouse)
        }
        if isDown { return }

        timer?.invalidate()
        timer = nil
        let click = onClick
        let dropped = held
        held = nil
        makeNote = nil
        onClick = nil
        if let note = dropped {
            note.drop()
        } else {
            click?()
        }
    }
}

// MARK: - Note window

final class NoteTextView: NSTextView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The strip along the top of a note. Drag it to move the note.
final class NoteHeader: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}

final class HeaderButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

/// Bottom-right corner. Drag it to resize the note.
final class ResizeGrip: NSView {
    private var startMouse = NSPoint.zero
    private var startFrame = NSRect.zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        Paper.ink.withAlphaComponent(0.3).setStroke()
        for inset in [CGFloat(5), CGFloat(9)] {
            let line = NSBezierPath()
            line.lineWidth = 1
            line.move(to: NSPoint(x: bounds.maxX - inset - 3, y: 3))
            line.line(to: NSPoint(x: bounds.maxX - 3, y: inset + 3))
            line.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startFrame = window?.frame ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window = window else { return }
        let mouse = NSEvent.mouseLocation
        let width = max(window.minSize.width, startFrame.width + mouse.x - startMouse.x)
        let height = max(window.minSize.height, startFrame.height - (mouse.y - startMouse.y))
        window.setFrame(NSRect(x: startFrame.minX, y: startFrame.maxY - height, width: width, height: height), display: true)
    }
}

final class PaperView: NSView {
    var paper: NSColor = Paper.at(0).color {
        didSet { needsDisplay = true }
    }
    var onHover: ((Bool) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        let sheet = NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3)
        let foot = paper.blended(withFraction: 0.07, of: .black) ?? paper
        NSGradient(starting: paper, ending: foot)?.draw(in: sheet, angle: -90)

        NSGraphicsContext.saveGraphicsState()
        sheet.addClip()
        NSColor.black.withAlphaComponent(0.07).setFill()
        NSRect(x: 0, y: bounds.maxY - NoteWindow.headerHeight, width: bounds.width, height: NoteWindow.headerHeight).fill(using: .sourceOver)
        NSGraphicsContext.restoreGraphicsState()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

final class NoteWindow: NSPanel, NSWindowDelegate, NSTextViewDelegate {
    static let headerHeight: CGFloat = 26

    private(set) var note: Note
    private unowned let app: AppDelegate
    private let paperView: PaperView
    private let scroll = NSScrollView()
    private let editor: NoteTextView
    private let closeButton = HeaderButton()
    private let menuButton = HeaderButton()

    init(note: Note, app: AppDelegate) {
        self.note = note
        self.app = app
        let size = note.frame.size
        paperView = PaperView(frame: NSRect(origin: .zero, size: size))
        editor = NoteTextView(frame: NSRect(x: 0, y: 0, width: size.width - 16, height: size.height - 46))
        super.init(contentRect: note.frame,
                   styleMask: [.borderless, .nonactivatingPanel, .resizable],
                   backing: .buffered,
                   defer: false)

        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = false
        animationBehavior = .none
        appearance = NSAppearance(named: .aqua)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        minSize = NSSize(width: 130, height: 100)
        contentView = paperView

        buildContents()
        applyStyle()
        editor.string = note.text
        editor.delegate = self
        delegate = self
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // Let the note pass under the menu bar while it is being pulled out.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    private func buildContents() {
        let b = paperView.bounds
        let top = NoteWindow.headerHeight

        let header = NoteHeader(frame: NSRect(x: 0, y: b.height - top, width: b.width, height: top))
        header.autoresizingMask = [.width, .minYMargin]
        paperView.addSubview(header)

        configure(closeButton, symbol: "xmark", label: "Close note", action: #selector(closeNote))
        closeButton.frame = NSRect(x: 4, y: 2, width: 22, height: 22)
        closeButton.autoresizingMask = [.maxXMargin]
        header.addSubview(closeButton)

        configure(menuButton, symbol: "ellipsis", label: "Color and options", action: #selector(showOptions))
        menuButton.frame = NSRect(x: b.width - 26, y: 2, width: 22, height: 22)
        menuButton.autoresizingMask = [.minXMargin]
        header.addSubview(menuButton)

        scroll.frame = NSRect(x: 8, y: 14, width: b.width - 16, height: b.height - top - 20)
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        editor.frame = NSRect(origin: .zero, size: scroll.contentSize)
        editor.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.drawsBackground = false
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        // Leave pasted commands and code exactly as typed.
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        scroll.documentView = editor
        paperView.addSubview(scroll)

        let grip = ResizeGrip(frame: NSRect(x: b.width - 16, y: 0, width: 16, height: 16))
        grip.autoresizingMask = [.minXMargin, .maxYMargin]
        paperView.addSubview(grip)

        paperView.onHover = { [weak self] inside in self?.showButtons(inside) }
        showButtons(false)
    }

    private func configure(_ button: HeaderButton, symbol: String, label: String, action: Selector) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.contentTintColor = Paper.ink.withAlphaComponent(0.65)
        button.toolTip = label
        button.target = self
        button.action = action
    }

    private func showButtons(_ visible: Bool) {
        closeButton.alphaValue = visible ? 1 : 0
        menuButton.alphaValue = visible ? 1 : 0
    }

    private func applyStyle() {
        paperView.paper = Paper.at(note.color).color
        editor.font = noteFont(note.fontSize)
        editor.textColor = Paper.ink
        editor.insertionPointColor = Paper.ink
        level = note.inFront ? .floating : .normal
    }

    // MARK: Pulling and dropping

    func carry(to mouse: NSPoint) {
        level = .popUpMenu
        setFrameOrigin(NSPoint(x: mouse.x - frame.width / 2, y: mouse.y - frame.height + NoteWindow.headerHeight / 2))
        if !isVisible { orderFrontRegardless() }
    }

    func drop() {
        applyStyle()
        keepOnScreen()
        focus()
    }

    func focus() {
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()
        makeFirstResponder(editor)
    }

    /// Moves the note fully inside whichever screen it is on or nearest to.
    func keepOnScreen() {
        let center = NSPoint(x: frame.midX, y: frame.maxY - 10)
        let target = NSScreen.screens.first { $0.frame.contains(center) }
            ?? NSScreen.screens.first { $0.frame.intersects(frame) }
            ?? NSScreen.main
        guard let area = target?.visibleFrame else { return }
        var f = frame
        f.size.width = min(f.width, area.width)
        f.size.height = min(f.height, area.height)
        f.origin.x = min(max(f.minX, area.minX), area.maxX - f.width)
        f.origin.y = min(max(f.minY, area.minY), area.maxY - f.height)
        setFrame(f, display: true)
        remember()
    }

    var isReachable: Bool {
        let handle = NSRect(x: frame.minX, y: frame.maxY - NoteWindow.headerHeight, width: frame.width, height: NoteWindow.headerHeight)
        return NSScreen.screens.contains {
            let overlap = $0.visibleFrame.intersection(handle)
            return overlap.width > 40 && overlap.height > 10
        }
    }

    // MARK: Saving

    private func remember() {
        note.frame = frame
        app.scheduleSave()
    }

    func windowDidMove(_ notification: Notification) { remember() }

    func windowDidResize(_ notification: Notification) {
        editor.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        invalidateShadow()
        remember()
    }

    func textDidChange(_ notification: Notification) {
        note.text = editor.string
        app.scheduleSave()
    }

    // MARK: Actions

    @objc private func closeNote() { app.close(self) }

    @objc private func showOptions() {
        let menu = NSMenu()
        for (index, paper) in Paper.all.enumerated() {
            let item = menu.addItem(withTitle: paper.name, action: #selector(pickColor(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = index == note.color ? .on : .off
            item.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
                paper.color.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
                return true
            }
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Bigger Text", action: #selector(biggerText), keyEquivalent: "+").target = self
        menu.addItem(withTitle: "Smaller Text", action: #selector(smallerText), keyEquivalent: "-").target = self
        menu.addItem(.separator())
        let front = menu.addItem(withTitle: "Keep in Front", action: #selector(toggleFront), keyEquivalent: "")
        front.target = self
        front.state = note.inFront ? .on : .off
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: menuButton.bounds.maxY + 4), in: menuButton)
    }

    @objc private func pickColor(_ sender: NSMenuItem) {
        note.color = sender.tag
        restyle()
    }

    @objc private func biggerText() {
        note.fontSize = min(note.fontSize + 2, 40)
        restyle()
    }

    @objc private func smallerText() {
        note.fontSize = max(note.fontSize - 2, 10)
        restyle()
    }

    @objc private func toggleFront() {
        note.inFront.toggle()
        restyle()
    }

    private func restyle() {
        applyStyle()
        app.scheduleSave()
    }

    // A menu bar app has no Edit menu on screen, so handle the usual shortcuts here.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods == [.command, .shift] {
            if key == "z" { editor.undoManager?.redo(); return true }
            if key == "+" || key == "=" { biggerText(); return true }
        }
        if mods == [.command] {
            switch key {
            case "c": editor.copy(nil)
            case "x": editor.cut(nil)
            case "v": editor.pasteAsPlainText(nil)
            case "a": editor.selectAll(nil)
            case "z": editor.undoManager?.undo()
            case "n": app.newNote(color: note.color, near: self)
            case "w": closeNote()
            case "=", "+": biggerText()
            case "-": smallerText()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

// MARK: - The pad that opens from the menu bar

final class PadSheet: NSView {
    let index: Int
    var onPress: ((Int) -> Void)?

    init(index: Int, frame: NSRect) {
        self.index = index
        super.init(frame: frame)
        toolTip = "Drag out a \(Paper.at(index).name.lowercased()) note"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("New \(Paper.at(index).name.lowercased()) note")
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onPress?(index) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func draw(_ dirtyRect: NSRect) {
        let paper = Paper.at(index).color
        // Three edges peeking out below, so it looks like a pad and not a swatch.
        for layer in (0..<4).reversed() {
            let offset = CGFloat(layer) * 2
            let sheet = NSRect(x: 2, y: 8 - offset, width: bounds.width - 4, height: bounds.height - 10)
            let path = NSBezierPath(roundedRect: sheet, xRadius: 2, yRadius: 2)
            (paper.blended(withFraction: CGFloat(layer) * 0.09, of: .black) ?? paper).setFill()
            path.fill()
        }
        NSColor.black.withAlphaComponent(0.07).setFill()
        NSRect(x: 2, y: bounds.height - 12, width: bounds.width - 4, height: 10).fill(using: .sourceOver)
    }
}

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let gesture = PullGesture()
    private var popoverClosedAt = Date.distantPast
    private var windows: [NoteWindow] = []
    private var closed: [Note] = []
    private var notesHidden = false
    private var lastColor = 0

    private let folder = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Peel", isDirectory: true)
    private var file: URL { folder.appendingPathComponent("notes.json") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Sticky notes")
            button.toolTip = "Drag down to pull out a sticky note"
            button.target = self
            button.action = #selector(iconPressed)
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }

        buildPad()
        load()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func applicationWillTerminate(_ notification: Notification) { save() }

    // MARK: Menu bar icon

    @objc private func iconPressed() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            if let button = statusItem.button {
                makeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 6), in: button)
            }
            return
        }
        // Clicking the icon while the pad is open closes the pad first. Don't reopen it.
        let wasOpen = popover.isShown || Date().timeIntervalSince(popoverClosedAt) < 0.3
        gesture.begin(
            makeNote: { [unowned self] in self.pull(color: self.lastColor) },
            onClick: { [unowned self] in
                if wasOpen { self.popover.performClose(nil) } else { self.openPad() }
            })
    }

    private func openPad() {
        guard let button = statusItem.button else { return }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverWillClose(_ notification: Notification) { popoverClosedAt = Date() }

    private func buildPad() {
        let side: CGFloat = 62
        let gap: CGFloat = 12
        let margin: CGFloat = 16
        let width = margin * 2 + side * 3 + gap * 2
        let height = margin + 24 + 10 + side * 2 + gap + margin
        let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))

        for index in Paper.all.indices {
            let column = CGFloat(index % 3)
            let row = CGFloat(index / 3)
            let frame = NSRect(x: margin + column * (side + gap),
                               y: height - margin - side - row * (side + gap),
                               width: side, height: side)
            let sheet = PadSheet(index: index, frame: frame)
            sheet.onPress = { [weak self] color in self?.sheetPressed(color) }
            view.addSubview(sheet)
        }

        let hint = NSTextField(labelWithString: "Drag a note out")
        hint.font = .systemFont(ofSize: 12)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: margin, y: margin + 3, width: 150, height: 17)
        view.addSubview(hint)

        let more = NSButton(image: NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More options")!,
                            target: self, action: #selector(showMore(_:)))
        more.isBordered = false
        more.toolTip = "More options"
        more.frame = NSRect(x: width - margin - 24, y: margin, width: 24, height: 24)
        view.addSubview(more)

        let controller = NSViewController()
        controller.view = view
        popover.contentViewController = controller
        popover.contentSize = view.frame.size
        popover.behavior = .transient
        popover.delegate = self
    }

    private func sheetPressed(_ color: Int) {
        gesture.begin(
            makeNote: { [unowned self] in
                self.popover.performClose(nil)
                return self.pull(color: color)
            },
            onClick: { [unowned self] in
                self.popover.performClose(nil)
                self.newNote(color: color, near: nil)
            })
    }

    @objc private func showMore(_ sender: NSButton) {
        makeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: Selector, enabled: Bool = true, on: Bool = false) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            item.state = on ? .on : .off
        }
        add("New Note", #selector(newFromMenu))
        add(notesHidden ? "Show All Notes" : "Hide All Notes", #selector(toggleHidden), enabled: !windows.isEmpty)
        add("Reopen Last Closed Note", #selector(reopen), enabled: !closed.isEmpty)
        menu.addItem(.separator())
        add("Open at Login", #selector(toggleLogin), on: SMAppService.mainApp.status == .enabled)
        menu.addItem(.separator())
        add("Quit Peel", #selector(quit))
        return menu
    }

    // MARK: Notes

    /// Makes a note for the pull gesture, which then positions it under the pointer.
    private func pull(color: Int) -> NoteWindow {
        setHidden(false)
        lastColor = color
        var note = Note()
        note.color = color
        let window = NoteWindow(note: note, app: self)
        windows.append(window)
        return window
    }

    func newNote(color: Int, near other: NoteWindow?) {
        let window = pull(color: color)
        if let other = other {
            window.setFrameOrigin(NSPoint(x: other.frame.minX + 26, y: other.frame.maxY - 26 - window.frame.height))
        } else if let icon = statusItem.button?.window?.frame {
            let step = CGFloat(windows.count % 8) * 22
            window.setFrameOrigin(NSPoint(x: icon.midX - window.frame.width / 2 - step,
                                          y: icon.minY - 12 - step - window.frame.height))
        }
        window.drop()
    }

    func close(_ window: NoteWindow) {
        if !window.note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            closed.append(window.note)
            closed = Array(closed.suffix(50))
        }
        window.orderOut(nil)
        windows.removeAll { $0 === window }
        save()
    }

    @objc private func newFromMenu() {
        popover.performClose(nil)
        newNote(color: lastColor, near: nil)
    }

    @objc private func reopen() {
        guard let note = closed.popLast() else { return }
        popover.performClose(nil)
        setHidden(false)
        let window = NoteWindow(note: note, app: self)
        windows.append(window)
        window.drop()
    }

    @objc private func toggleHidden() { setHidden(!notesHidden) }

    private func setHidden(_ hide: Bool) {
        guard hide != notesHidden else { return }
        notesHidden = hide
        for window in windows {
            if hide { window.orderOut(nil) } else { window.orderFrontRegardless() }
        }
    }

    @objc private func screensChanged() {
        for window in windows where !window.isReachable { window.keepOnScreen() }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Open at Login"
            alert.informativeText = "\(error.localizedDescription)\n\nYou can add Peel yourself in System Settings > General > Login Items."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Storage

    func scheduleSave() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(save), object: nil)
        perform(#selector(save), with: nil, afterDelay: 0.4)
    }

    @objc private func save() {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let state = SavedState(notes: windows.map { $0.note }, closed: closed)
            try encoder.encode(state).write(to: file, options: .atomic)
        } catch {
            NSLog("Peel could not save notes: \(error)")
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: file) else { return }
        guard let state = try? JSONDecoder().decode(SavedState.self, from: data) else {
            // Never overwrite a file we couldn't read. Set it aside instead.
            let stamp = Int(Date().timeIntervalSince1970)
            try? FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("notes-unreadable-\(stamp).json"))
            return
        }
        closed = state.closed
        windows = state.notes.map { NoteWindow(note: $0, app: self) }
        for window in windows {
            if !window.isReachable { window.keepOnScreen() }
            window.orderFrontRegardless()
        }
    }
}

@main
enum Peel {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
