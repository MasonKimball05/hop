import AppKit
import HopCore
import SwiftUI

/// Runs the island: where its window is, when it opens and closes, and when it hides.
@MainActor
final class IslandController {
    static let messagesKey = "island.messages", messageTimeKey = "island.messageTime", tapKey = "island.tap", waitKey = "island.hoverWait", dragKey = "island.openOnDrag"
    static let onKey = "island.on", hoverKey = "island.hover", fullScreenKey = "island.hideInFullScreen"
    /// Whether what's beside the camera keeps clear of the menus and icons there.
    static let fitsKey = "island.fitsMenuBar"
    /// On unless it's been turned off.
    static func isOn(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var opensOnHover: Bool { UserDefaults.standard.bool(forKey: hoverKey) }
    static var notchScreen: NSScreen? { NSScreen.screens.first { notch(of: $0) != nil } }

    /// How long the pointer rests on it before it opens, in seconds.
    static let usualWait = 0.18
    private static var wait: Double { UserDefaults.standard.object(forKey: waitKey) as? Double ?? usualWait }
    private static var messageTime: Double { UserDefaults.standard.object(forKey: messageTimeKey) as? Double ?? 1 }

    let model = IslandModel()
    private let drags = FileDrags()
    private let menuBar = MenuBarRoom()
    /// What's free in the menu bar, as last measured.
    private(set) var free = Island.unseen
    /// Swiped out over the menus of the app in front, which left it too little room.
    private(set) var isPulledOut = false
    /// What it may take; `model.room` follows it.
    private var room: Island.Sides { isPulledOut ? Island.pulledOut(free) : free }
    /// When it was last swiped out or back, as a mouse's wheel turns several times for one.
    private var slidAt = ContinuousClock.now - .seconds(60)
    private var dragging: Task<Void, Never>?
    /// Whether the mouse button is down; a stand-in in checks.
    var isPressed: () -> Bool = { NSEvent.pressedMouseButtons & 1 == 1 }
    /// It went away in the middle of dictating, so the words need somewhere else to show.
    var lostWords: () -> Void = {}
    private(set) var panel: IslandPanel?
    /// Not from the test runner: it would cover the notch of whoever runs them.
    var mayShow = Bundle.main.bundleURL.pathExtension == "app"
    /// Whether an app is full screen there; checks say for themselves.
    var isCovered: (NSScreen) -> Bool = { IslandController.isFullScreen($0) }
    private var notch = CGRect.zero
    private var monitors: [Any] = []
    /// Only while it's put away.
    private var returning: Any?
    private var swipe = Swipe()
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var hover: Task<Void, Never>?
    /// Opened with a shortcut, so it stays up even where it would hide.
    private var isSummoned = false
    private var escape: HotKey?
    /// One of its menus is open, which can reach past its edge.
    private var isInMenu = false
    private var closedAt = ContinuousClock.now - .seconds(60)
    private var watching: Task<Void, Never>?
    /// Where the pointer is; a stand-in in checks.
    var pointerAt: () -> CGPoint = { NSEvent.mouseLocation }
    private var messageEnd: Task<Void, Never>?
    private var offerEnd: Task<Void, Never>?
    /// Counts changes of size, so an animation that was overtaken doesn't shrink the window.
    private var change = 0

    /// Puts it up, or takes it down when it's off or there's no notch.
    func update() {
        guard Self.isOn(Self.onKey), let screen = Self.notchScreen, let notch = Self.notch(of: screen) else { return remove() }
        self.notch = notch
        model.notch = notch.size
        if panel == nil { make() }
        model.isOpen = false
        escape = nil
        isSummoned = false
        model.drop = nil
        drags.update(Self.isOn(Self.dragKey))
        model.isPointed = false
        model.isLifted = false
        model.stage = model.wanted
        if !Self.isOn(Self.fitsKey) {
            menuBar.stop()
            free = .open
        } else {
            if free == .open { free = Island.unseen } // just turned on, so not measured yet
            if mayShow { menuBar.watch(notch, on: screen) }
        }
        model.room = room
        fit(roomy: false)
        showOrHide()
    }

    /// Displays were connected, removed or rearranged. Whether that calls for `update`: the
    /// notch has come, gone or moved. Told by the app, as there's nothing here to notice a
    /// notch coming back after the lid was closed.
    func screensChanged() -> Bool {
        let now = Self.isOn(Self.onKey) ? Self.notchScreen.flatMap(Self.notch) : nil
        return now != (panel == nil ? nil : notch)
    }

    func set(_ activities: [Island.Activity]) {
        // You've just started something here. Not songs and Claude, which come and go all day.
        let mine: Set<Island.Activity.Kind> = [.focus, .rest, .convert, .download, .awake]
        if model.isTucked, activities.contains(where: { new in mine.contains(new.kind) && !new.isQuiet && !model.activities.contains { $0.kind == new.kind } }) { model.isTucked = false }
        if activities != model.activities { model.activities = activities }
        restage() // a page's own list can change with no card that does
    }

    /// Whether you'd see something said here: it's up, and on the display you're using.
    private var isInSight: Bool {
        panel?.isVisible == true && model.words == nil && Self.notchScreen.map { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } == true
    }

    /// Drops a line out of the notch. False when the island isn't there to show it.
    @discardableResult
    func say(_ text: String, symbol: String, action: FocusNextPanel.Choice? = nil, id: String? = nil) -> Bool {
        guard isInSight, !model.isOpen, Self.isOn(Self.messagesKey) else { return false }
        // Longer for more to read, or something to click.
        show(.init(text: text, symbol: symbol, choices: action.map { [$0] } ?? [], id: id),
             for: max(2.2, Double(text.count) * 0.05) * Self.messageTime + (action == nil ? 0 : 2.5))
        return true
    }

    /// Takes down what was said, if it's one of these.
    func take(_ ids: Set<String>) {
        guard let id = model.message?.id, ids.contains(id) else { return }
        messageEnd?.cancel()
        model.message = nil
        restage()
    }

    /// Asks what's next. It drops out for a while, then waits beside the camera until
    /// something's chosen or it's no longer worth asking.
    func offer(_ text: String, symbol: String, choices: [FocusNextPanel.Choice]) -> Bool {
        guard isInSight, !model.isOpen else { return false }
        let offer = IslandModel.Message(text: text, symbol: symbol, choices: choices, asks: true)
        model.offer = offer
        model.isTucked = false
        show(offer, for: 15)
        offerEnd?.cancel()
        offerEnd = Task {
            try? await Task.sleep(for: .seconds(120))
            if !Task.isCancelled { endOffer() }
        }
        return true
    }

    func endOffer() {
        offerEnd?.cancel()
        guard model.offer != nil else { return }
        model.offer = nil
        if model.message?.asks == true { model.message = nil }
        restage()
    }

    private func show(_ message: IslandModel.Message, for seconds: Double) {
        model.message = message
        restage()
        messageEnd?.cancel()
        messageEnd = Task {
            try? await Task.sleep(for: .seconds(seconds))
            // Not from under the pointer.
            while !Task.isCancelled, isUnderPointer { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled else { return }
            model.message = nil
            restage()
        }
    }

    private func dismiss() {
        messageEnd?.cancel()
        model.message = nil
        endOffer()
        restage()
    }

    /// Shows the words as they're said; nil once it's over. False when it can't.
    @discardableResult
    func dictate(_ words: DictateAnywhere.Words?) -> Bool {
        if words != nil {
            guard isInSight else { return false }
            hover?.cancel()
            messageEnd?.cancel()
            model.message = nil
            model.isOpen = false
            escape = nil // dictating has its own
            isSummoned = false
        } else if model.words == nil { return false }
        model.words = words
        restage()
        if words == nil { showOrHide() }
        return true
    }

    func open() {
        guard panel?.isVisible == true, !model.isOpen, model.words == nil else { return }
        hover?.cancel()
        model.isTucked = false
        if let offer = model.offer {
            if model.message?.asks != true { show(offer, for: 15) }
            return
        }
        messageEnd?.cancel()
        model.message = nil
        model.page = .home
        model.isOpen = true
        if Self.isOn(Self.tapKey) { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        restage()
    }

    /// A shortcut was pressed: opens on `page`, over a full-screen app too, or closes it if
    /// it's there already. False when there's no island to open.
    func toggle(_ page: Island.Page) -> Bool {
        guard let panel, model.words == nil else { return false }
        if model.isOpen {
            if model.page == page { close() } else { go(page) }
            return true
        }
        isSummoned = true
        if !panel.isVisible, mayShow { panel.orderFrontRegardless() }
        hover?.cancel()
        messageEnd?.cancel()
        model.message = nil
        model.page = page
        model.isOpen = true
        model.isTucked = false
        // The keyboard stays with the app you're in, all but this.
        escape = HotKey(keyCode: 53, modifiers: 0, id: 997) { [weak self] in self?.close() }
        restage()
        return true
    }

    func go(_ page: Island.Page) {
        guard model.isOpen else { return }
        model.page = page
        restage()
    }

    /// Into the notch, so what's beside it in the menu bar can be seen.
    func tuck() {
        guard model.words == nil else { return }
        close()
        messageEnd?.cancel()
        model.message = nil
        isPulledOut = false
        model.isTucked = true
        restage()
    }

    /// The mouse went down. True if that opened it, which it does when it's closed and the
    /// pointer is where it is, or is about to be. Not left to a tap on the drawing: one that
    /// moves a little, or lands on a part still growing, isn't a tap.
    func pressed() -> Bool {
        guard !model.isOpen, model.words == nil, model.message == nil, model.drop == nil, isUnderPointer else { return false }
        open()
        return model.isOpen || model.message != nil
    }

    /// Up or right closes what's open, and puts away what isn't. Left brings that back, or
    /// pulls it out whole where the menus leave it too little room.
    func swiped(_ way: Swipe.Way) {
        switch way {
        case .down: open()
        case .left:
            guard !model.isOpen, slidAt.duration(to: .now) > .milliseconds(600) else { return }
            let wasTucked = model.isTucked
            model.isTucked = false
            // Put away and brought back, a symbol will do; nothing at all wouldn't.
            let pulls = model.wanted == .beside && !Island.fits(in: room) && (!wasTucked || isHidden)
            guard wasTucked || pulls else { return }
            if pulls { isPulledOut = true }
            slidAt = .now
            restage()
        case .up, .right:
            if model.isOpen { return close() }
            // Easily done by accident, so not when there's nothing to put away: what came
            // up later would be missing.
            if way == .right, model.wanted == .rest || isHidden { return }
            if isPulledOut, model.wanted == .beside {
                isPulledOut = false
                closedAt = .now
                slidAt = .now
                return restage()
            }
            // A mouse's wheel turns several times for what was meant as one.
            if closedAt.duration(to: .now) > .milliseconds(600) { tuck() }
        }
    }

    /// There's something to show beside the camera, and no room for even its symbol.
    private var isHidden: Bool { model.wanted == .beside && Island.layout(in: room) == .none }

    /// Another app's menus may leave it room, so it goes back to keeping clear of them.
    func appChanged() {
        guard isPulledOut else { return }
        isPulledOut = false
        restage()
    }

    /// While it's put away, or has no room, a swipe left counts where its side would be too:
    /// the pointer is still there after a swipe right, but the window isn't.
    private func watchForReturn() {
        let isNeeded = (model.isTucked || isHidden) && !model.isOpen && panel?.isVisible == true
        if !isNeeded, let returning {
            NSEvent.removeMonitor(returning)
            self.returning = nil
        } else if isNeeded, returning == nil {
            swipe = Swipe()
            returning = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, self.isWhereSideWas(self.pointerAt()), self.swipe.follow(event) == .left else { return }
                    self.swiped(.left)
                }
            }
        }
    }

    func isWhereSideWas(_ pointer: CGPoint) -> Bool {
        let room = Island.pulledOut(free)
        return Island.isOn(pointer, size: Island.size(.beside, notch: notch.size, room: room), notch: notch, shift: Island.shift(.beside, room: room))
    }

    func close() {
        hover?.cancel()
        guard model.isOpen else { return }
        closedAt = .now
        model.isOpen = false
        escape = nil
        restage()
        guard isSummoned else { return }
        isSummoned = false
        // Back out of the way, if it came over a full-screen app, once it has shrunk.
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !model.isOpen { showOrHide() }
        }
    }

    // MARK: Dropping files

    /// Files are being dragged, somewhere. False when it won't take them.
    @discardableResult
    func dragBegan(_ files: [URL], isNear: Bool = false) -> Bool {
        guard panel?.isVisible == true, model.words == nil, !model.isOpen, model.drop == nil, let file = files.first else { return false }
        hover?.cancel()
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder)
        model.drop = .init(files: files, places: Shelf.drops(count: files.count, canConvert: !isFolder.boolValue && FileConversion.kind(of: file) != nil,
                                                              canAsk: !isFolder.boolValue && FileAttachment.canRead(file),
                                                              canSend: MiniPCWatcher.address != nil && !files.contains(where: \.hasDirectoryPath)), isNear: isNear)
        restage()
        // The pointer can't be followed the usual way during a drag, and nothing says when
        // one ends somewhere else.
        dragging?.cancel()
        dragging = Task {
            while !Task.isCancelled, model.drop != nil {
                try? await Task.sleep(for: .milliseconds(40))
                guard !Task.isCancelled else { return }
                if isPressed() {
                    followDrag()
                } else {
                    // Let go: a moment for it to arrive, if it was let go here.
                    try? await Task.sleep(for: .milliseconds(300))
                    if !Task.isCancelled { dragEnded() }
                }
            }
        }
        return true
    }

    private func followDrag() {
        guard var drop = model.drop else { return }
        let pointer = pointerAt(), size = Island.size(.dropping(drop.places.count), notch: notch.size)
        // Opens before the pointer gets to it, so the places are there when it does.
        drop.isNear = Island.isOn(pointer, size: size, notch: notch, slack: drop.isNear ? 70 : 40)
        drop.over = drop.isNear && Island.isOn(pointer, size: size, notch: notch)
            ? Shelf.place(at: pointer.x - (notch.midX - size.width / 2), width: size.width, count: drop.places.count) : nil
        guard drop != model.drop else { return }
        model.drop = drop
        restage()
    }

    /// Whether files let go now would be taken.
    private func canDrop() -> Bool {
        followDrag()
        return model.drop?.over != nil
    }

    private func dropped(_ files: [URL]) -> Bool {
        followDrag()
        guard let drop = model.drop, let over = drop.over, !files.isEmpty else { return false }
        let place = drop.places[over]
        dragEnded()
        // A different file from the one the places were for can't happen, but would be kept.
        model.received(files.count == drop.files.count ? place : .keep, files)
        return true
    }

    func dragEnded() {
        dragging?.cancel()
        guard model.drop != nil else { return }
        model.drop = nil
        restage()
    }

    // MARK: Size

    /// The window grows first, then the shape inside it; on the way back the shape shrinks
    /// first and the window follows, so the window itself is never what's animated.
    private func restage() {
        measure()
        watchForReturn()
        let next = model.wanted, lifted = model.wantsLift
        guard let panel, next != model.stage || lifted != model.isLifted || room != model.room else { return }
        change += 1
        let number = change
        let roomy = Island.window(Island.size(next, notch: notch.size, room: room), notch: notch, shift: Island.shift(next, room: room), roomy: true)
        panel.place(panel.frame.union(roomy), around: notch.midX)
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let spring: Animation = still ? .easeInOut(duration: 0.12)
            : next.isOpen ? .spring(response: 0.42, dampingFraction: 0.74) : .spring(response: 0.36, dampingFraction: 0.86)
        withAnimation(spring, completionCriteria: .removed) {
            model.stage = next
            model.isLifted = lifted
            model.room = room
        } completion: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.change == number else { return }
                self.fit(roomy: next.isOpen || next.isDropping)
                self.lookForPointer()
            }
        }
    }

    /// Only worth keeping up with the menu bar while there's something beside the camera, or
    /// about to be.
    private func measure() { menuBar.isNeeded = Self.isOn(Self.fitsKey) && panel?.isVisible == true && (model.wanted == .beside || model.isPointed) }

    func measured(_ now: Island.Sides) {
        free = now
        restage()
    }

    private func fit(roomy: Bool) {
        panel?.place(Island.window(model.size, notch: notch, shift: model.shift, roomy: roomy), around: notch.midX)
    }

    /// Checks where the pointer really is. macOS only says when it crosses the window, which
    /// is bigger than the shape while that moves, and says it wrongly as the window changes
    /// size; so that's a reason to look, and not believed by itself.
    private func lookForPointer() {
        let isPointed = isUnderPointer
        guard isPointed != model.isPointed else { return }
        model.isPointed = isPointed
        restage()
        openOrCloseForPointer()
        guard isPointed else { return }
        // Nothing may say when it leaves, so keep looking until it has.
        watching?.cancel()
        watching = Task {
            while !Task.isCancelled, model.isPointed {
                try? await Task.sleep(for: .milliseconds(80))
                if !Task.isCancelled { lookForPointer() }
            }
        }
    }

    /// Goes by the shape as it will be once it's done moving, so it can't flicker while it does.
    private var isUnderPointer: Bool {
        panel?.isVisible == true && Island.isOn(pointerAt(), size: model.size, notch: notch, shift: model.shift, slack: model.isPointed ? 3 : 0)
    }

    // MARK: Window

    private func make() {
        let panel = IslandPanel(rootView: IslandView(model: model))
        panel.catcher.entered = { [weak self] files in
            guard let self else { return false }
            return self.model.drop != nil || self.dragBegan(files, isNear: true)
        }
        panel.catcher.moved = { [weak self] in self?.canDrop() ?? false }
        panel.catcher.dropped = { [weak self] in self?.dropped($0) ?? false }
        drags.began = { [weak self] files in
            guard let self, let screen = Self.notchScreen, NSMouseInRect(self.pointerAt(), screen.frame, false) else { return }
            self.dragBegan(files)
        }
        menuBar.changed = { [weak self] in
            self?.measured($0)
        }
        panel.host.pointerMoved = { [weak self] in self?.lookForPointer() }
        panel.pressed = { [weak self] in self?.pressed() ?? false }
        panel.host.swiped = { [weak self] in self?.swiped($0) }
        self.panel = panel
        model.open = { [weak self] in self?.open() }
        model.close = { [weak self] in self?.close() }
        model.tuck = { [weak self] in self?.tuck() }
        model.go = { [weak self] in self?.go($0) }
        model.dismiss = { [weak self] in self?.dismiss() }

        // A click anywhere else closes it, in another app or in Hop.
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            let isLeft = event.type == .leftMouseDown && !event.modifierFlags.contains(.control)
            // Where it's still growing there's nothing drawn yet, and the click goes to what's behind.
            MainActor.assumeIsolated { if let self, !self.isInMenu, !(isLeft && self.pressed()) { self.close() } }
        }) { monitors.append(outside) }
        if let own = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated { if let self, !self.isInMenu, event.window !== self.panel { self.close() } }
            return event
        }) { monitors.append(own) }

        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.activeSpaceDidChangeNotification) { $0.spaceChanged() }
        observe(workspace, NSWorkspace.didActivateApplicationNotification) { $0.appChanged(); $0.spaceChanged() }
        observe(.default, NSMenu.didBeginTrackingNotification) { $0.isInMenu = true; $0.hover?.cancel() }
        observe(.default, NSMenu.didEndTrackingNotification) { $0.isInMenu = false; $0.openOrCloseForPointer() }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor (IslandController) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { act(self) } }
        }))
    }

    private func remove() {
        hover?.cancel()
        messageEnd?.cancel()
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        if let returning { NSEvent.removeMonitor(returning) }
        returning = nil
        observers.forEach { $0.removeObserver($1) }
        observers = []
        panel?.orderOut(nil)
        panel = nil
        watching?.cancel()
        escape = nil
        isSummoned = false
        dragging?.cancel()
        drags.update(false)
        menuBar.stop()
        model.drop = nil
        model.isPointed = false
        model.isLifted = false
        change += 1
        offerEnd?.cancel()
        model.isOpen = false
        model.message = nil
        model.offer = nil
        let wasDictating = model.words != nil
        model.words = nil
        if wasDictating { lostWords() }
    }

    private func openOrCloseForPointer() {
        let inside = model.isPointed
        hover?.cancel()
        guard Self.opensOnHover, inside != model.isOpen, !isInMenu, model.message == nil, model.offer == nil, model.drop == nil else { return }
        // Not for a pointer just passing by, and not the moment it slips off the edge.
        hover = Task {
            try? await Task.sleep(for: .seconds(inside ? Self.wait : 0.35))
            // Not while something's being dragged out of it.
            while !inside, !Task.isCancelled, isPressed() { try? await Task.sleep(for: .milliseconds(200)) }
            guard !Task.isCancelled else { return }
            if inside { open() } else { close() }
        }
    }

    // MARK: Where

    private static func notch(of screen: NSScreen) -> CGRect? {
        Island.notch(screen: screen.frame, left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea)
    }

    private func spaceChanged() {
        showOrHide()
        // The menu bar slides in and out, so look again once it has.
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            showOrHide()
            try? await Task.sleep(for: .milliseconds(1300))
            showOrHide()
        }
    }

    private func showOrHide() {
        guard let panel, let screen = Self.notchScreen else { return }
        if Self.isOn(Self.fullScreenKey), isCovered(screen) {
            guard model.words == nil, !(isSummoned && model.isOpen) else { return } // once it's done
            close()
            panel.orderOut(nil)
        } else if !panel.isVisible {
            if mayShow { panel.orderFrontRegardless() }
        }
        measure()
    }

    private static func isFullScreen(_ screen: NSScreen) -> Bool {
        guard let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        func frames(_ isWanted: ([String: Any]) -> Bool) -> [CGRect] {
            list.filter(isWanted).compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
        }
        let frame = CGRect(x: screen.frame.minX, y: primary.frame.maxY - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
        let menuLevel = NSWindow.Level.mainMenu.rawValue
        return Island.isFullScreen(
            frame,
            menuBars: frames { $0[kCGWindowLayer as String] as? Int == menuLevel && $0[kCGWindowOwnerName as String] as? String == "Window Server" },
            fullScreenBars: frames { $0[kCGWindowOwnerName as String] as? String == "MenuBarAgent" },
            docks: frames { $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.dockWindow)) && $0[kCGWindowOwnerName as String] as? String == "Dock" },
            windows: frames { $0[kCGWindowLayer as String] as? Int == 0 },
            hidesMenuBar: UserDefaults.standard.bool(forKey: "_HIHideMenuBar"))
    }
}

/// Over the menu bar, on every Space. It never takes the keyboard: the app you're in keeps
/// it, and automatic updates wait for windows that can.
final class IslandPanel: NSPanel {
    let host: IslandHost
    let catcher = FileCatcher()
    var pressed: () -> Bool = { false }
    /// Bigger than the island ever gets.
    private static let canvas = NSSize(width: 720, height: 560)

    init(rootView: IslandView) {
        host = IslandHost(rootView: rootView)
        super.init(contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .statusBar
        hidesOnDeactivate = false
        isMovable = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        // The drawing never moves or changes size; the window just shows more or less of
        // it. Drawn to the window's size, the shape slid across as the window grew.
        let frame = catcher
        frame.clipsToBounds = true
        frame.autoresizesSubviews = false
        host.frame.size = Self.canvas
        frame.addSubview(host)
        contentView = frame
    }

    /// Moves the window, keeping the middle of the drawing at `middle` and its top at the top.
    func place(_ frame: CGRect, around middle: CGFloat) {
        host.setFrameOrigin(NSPoint(x: middle - frame.minX - Self.canvas.width / 2, y: frame.height - Self.canvas.height))
        setFrame(frame, display: true)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, !event.modifierFlags.contains(.control), pressed() { return }
        if event.type == .scrollWheel, host.follow(event) { return }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // macOS would move it down, out of the menu bar.
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }
}

final class IslandHost: NSHostingView<IslandView> {
    /// The pointer came, moved or went.
    var pointerMoved: () -> Void = {}
    var swiped: (Swipe.Way) -> Void = { _ in }
    private var swipe = Swipe()
    /// Not acted on yet, in case it's for a list.
    private var upOrDown: Swipe.Way?

    required init(rootView: IslandView) {
        super.init(rootView: rootView)
        // Its whole point is to be where the camera is, which counts as unsafe.
        safeAreaRegions = []
        sizingOptions = []
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    // The first click does something, though Hop is never the active app.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self && $0.userInfo?["island"] != nil }.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: ["island": true]))
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        pointerMoved()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        pointerMoved()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        pointerMoved()
    }

    override func scrollWheel(with event: NSEvent) {
        // Only what a list on the page didn't want gets here.
        if let upOrDown { swiped(upOrDown) }
        upOrDown = nil
    }

    /// Sees every swipe first, as a list would keep the sideways ones too. True if it's done with.
    func follow(_ event: NSEvent) -> Bool {
        upOrDown = nil
        let way = swipe.follow(event)
        if way == .left || way == .right { swiped(way!) } else { upOrDown = way }
        return swipe.way == .left || swipe.way == .right
    }
}

extension Swipe {
    /// The way it goes, once for each swipe, or for each turn of a mouse's wheel.
    mutating func follow(_ event: NSEvent) -> Way? {
        // What's left of its momentum does nothing.
        guard event.momentumPhase.isEmpty else { return nil }
        let sign = event.isDirectionInvertedFromDevice ? 1.0 : -1.0, x = event.scrollingDeltaX * sign, y = event.scrollingDeltaY * sign
        if event.phase.isEmpty { // a mouse wheel
            begin()
            guard x != 0 || y != 0 else { return nil }
            return abs(x) > abs(y) ? (x > 0 ? .right : .left) : (y > 0 ? .down : .up)
        }
        if event.phase == .began { begin() }
        return move(x: x, y: y)
    }
}
