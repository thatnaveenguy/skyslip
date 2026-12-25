import AppKit
#if DEBUG
import Combine
import DailyCore

/// Test hooks for driving and capturing the real running app, without Screen
/// Recording permission. Off unless launched with `DAILY_DEBUG=1` in a debug
/// bundle (`CONFIGURATION=debug scripts/bundle.sh`):
///
///   open build/*.app --env DAILY_DEBUG=1 --env DAILY_CAPTURE_DIR="$HOME/Library/Containers/com.nobodyme.daily/Data/tmp/shots"
///   scripts/debug.sh expand | cards | list | next | prev | older | newer | today | collapse | hover | hide | capture | refresh
///   scripts/debug.sh clock:<ISO 8601>   (pretend it's this time and re-evaluate the 9:00 AM release gate)
///   scripts/debug.sh key:up | key:down | key:left | key:right | key:t | key:esc | key:return | key:space | key:cmd-plus | key:cmd-minus | key:cmd-1 … key:cmd-9
///   scripts/debug.sh cmd:down | cmd:up   (⌘ pressed alone, or released: List's ⌘1–⌘9 badges; cmd:down captures them)
///   scripts/debug.sh text:large | text:medium | text:small   (the menu's List Text Size)
///   scripts/debug.sh click:<x>,<y>   (points from the black shape's top-left)
///   scripts/debug.sh drag:<x>,<y>,<dy>[,<ms>]   (press, move dy points down (negative is up) over ms, release)
///   scripts/debug.sh swipe:up | swipe:down | swipe:left | swipe:right | swipe:flick | wheel:up | wheel:down
///   scripts/debug.sh burst:<command>   (runs the command, capturing the screen around the panel for 0.8 s)
///   scripts/debug.sh watch:<command>   (runs the command, logging main-thread stalls over 20 ms for 0.8 s)
///   scripts/debug.sh menu | menu:<item> | menu@<x>,<y>[:<item>] | menu-click@<x>,<y>[:<item>] | about | bug-url
///   scripts/debug.sh listen | listen-toggle | listen-next | listen-prev | listen-stop
///   scripts/debug.sh feed:<path>   (show this feed file as if just fetched; inside the container)
///
/// `menu` right-clicks the middle of the shape's top, captures the menu that
/// opens and closes it again. `menu:<item>` types the item's name, as a person
/// can in any menu, presses → to open its submenu, and captures both together.
/// `menu@<x>,<y>` right-clicks that point instead (points from the black
/// shape's top-left), so a story's own menu opens. `menu-click@<x>,<y>` left-clicks
/// that point instead, for a menu a button opens (a card's "+3 more"), and
/// with `:<item>` chooses that item: it presses ↓ down to it and Return, as
/// a person can. `about` opens the About window and captures it.
/// `bug-url` logs the link *Report a bug…* would open, without opening it.
///
///   scripts/debug.sh check-updates | windows | quit
///
/// `check-updates` is the menu's "Check for updates…", and captures Sparkle's
/// windows every 3 seconds for 30 seconds (its alerts are modal, and block
/// commands until they close). `windows` captures every
/// other window the app has open, such as Sparkle's. `quit` quits the way the
/// menu's Quit does, so an update Sparkle has downloaded gets installed (a
/// `pkill` would skip that).
///
/// `key:`, `click:` and `drag:` post real events to the panel, so they go through
/// the same monitors and views as a person's keys and clicks. `swipe:` posts the
/// scroll events of one hard trackpad swipe (fingers moving, then momentum),
/// and `wheel:` five quick turns of a mouse wheel.
///
/// Each change saves what the panel is really drawing (the live view, not a
/// re-render) to DAILY_CAPTURE_DIR.
@MainActor
final class DebugHooks {
    static let notification = Notification.Name("com.nobodyme.daily.debug")

    /// Appends a line to debug.log in DAILY_CAPTURE_DIR.
    static func log(_ line: @autoclosure () -> String) {
        guard let dir = ProcessInfo.processInfo.environment["DAILY_CAPTURE_DIR"] else { return }
        let file = URL(fileURLWithPath: dir).appendingPathComponent("debug.log")
        let data = Data("\(Date().timeIntervalSince1970) \(line())\n".utf8)
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile(); handle.write(data); try? handle.close()
        } else {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file)
        }
    }

    private let model: NotchModel
    private let panel: NSPanel
    private let captureDir: URL?
    private var counter = 0
    private var cancellables: Set<AnyCancellable> = []
    private var observer: NSObjectProtocol?
    private var menuObserver: NSObjectProtocol?
    private var openMenu: NSMenu?

    static func installIfEnabled(model: NotchModel, panel: NSPanel, shapeFrame: @escaping () -> NSRect) -> DebugHooks? {
        guard ProcessInfo.processInfo.environment["DAILY_DEBUG"] == "1" else { return nil }
        return DebugHooks(model: model, panel: panel, shapeFrame: shapeFrame)
    }

    /// Where the shape drawn in the panel is on screen. Open in Cards, the
    /// panel is wider than it (`NotchLayout.panelSize`).
    private let shapeFrame: () -> NSRect

    /// A point given from the shape's top-left, as the commands take them, in
    /// the panel's coordinates, which run up from its bottom-left.
    private func panelPoint(x: Double, y: Double) -> NSPoint {
        let shape = shapeFrame().offsetBy(dx: -panel.frame.minX, dy: -panel.frame.minY)
        return NSPoint(x: shape.minX + x, y: shape.maxY - y)
    }

    private init(model: NotchModel, panel: NSPanel, shapeFrame: @escaping () -> NSRect) {
        self.model = model
        self.panel = panel
        self.shapeFrame = shapeFrame
        captureDir = ProcessInfo.processInfo.environment["DAILY_CAPTURE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let captureDir { try? FileManager.default.createDirectory(at: captureDir, withIntermediateDirectories: true) }

        observer = DistributedNotificationCenter.default().addObserver(forName: Self.notification, object: nil, queue: .main) { [weak self] note in
            let command = note.object as? String ?? ""
            MainActor.assumeIsolated { self?.run(command) }
        }

        model.$listening
            .map { $0.map { "\($0.briefing.date) story=\($0.story.map(String.init) ?? "opening") paused=\($0.isPaused)" } ?? "none" }
            .removeDuplicates()
            .dropFirst()
            .sink { Self.log("listening \($0)") }
            .store(in: &cancellables)
        Publishers.CombineLatest(model.$state, model.$viewMode)
            .map { state, view in (state.mode, view, state.dayIndex, state.cardIndex, state.isSheetOpen) }
            .removeDuplicates { $0 == $1 }
            .dropFirst()
            .debounce(for: .milliseconds(700), scheduler: RunLoop.main)
            .sink { [weak self] mode, view, day, card, sheet in
                self?.capture("\(mode)-\(view)-day\(day)-card\(card)\(sheet ? "-sheet" : "")")
            }
            .store(in: &cancellables)
        model.$textSize
            .dropFirst()
            .removeDuplicates()
            .debounce(for: .milliseconds(700), scheduler: RunLoop.main)
            .sink { [weak self] size in self?.capture("text-\(size.rawValue)") }
            .store(in: &cancellables)
        model.$whatsNew
            .dropFirst()
            .removeDuplicates()
            .debounce(for: .milliseconds(700), scheduler: RunLoop.main)
            .sink { [weak self] sheet in self?.capture(sheet == nil ? "whats-new-closed" : "whats-new") }
            .store(in: &cancellables)
        model.$copied
            .dropFirst()
            .sink { copied in Self.log("copied \(copied.map { "\($0.what) \"\($0.title)\"" } ?? "cleared")") }
            .store(in: &cancellables)
        model.listHover.$item
            .dropFirst()
            .removeDuplicates()
            .sink { title in Self.log("hoveredItem \(title.map { "\"\($0.prefix(40))\"" } ?? "none")") }
            .store(in: &cancellables)
    }

    private func run(_ command: String) {
        Self.log("\(command)")
        if command.hasPrefix("burst:") {
            watchStalls()
            burst()
            return run(String(command.dropFirst("burst:".count)))
        }
        if command.hasPrefix("watch:") {
            watchStalls()
            return run(String(command.dropFirst("watch:".count)))
        }
        switch command {
        case "expand": model.expand()
        case "collapse": model.collapse()
        case "list": model.switchView(to: .list)
        case "cards": model.switchView(to: .cards)
        case "next": model.nextCard()
        case "prev": model.previousCard()
        case "hover": model.hoverNotch()
        case "older": model.showOlderDay()
        case "newer": model.showNewerDay()
        case "today": model.showToday()
        case "hide": model.hideForToday()
        case "menubar": model.setPlacement(.menuBar)
        case "notch": model.setPlacement(.notch)
        case "swap-arrows": model.cardArrowKeys = model.cardArrowKeys.swapped
        case "listen": model.listen()
        case "listen-toggle": model.toggleListening()
        case "listen-next": model.listenNext()
        case "listen-prev": model.listenPrevious()
        case "listen-stop": model.stopListening()
        case let path where path.hasPrefix("feed:"): loadFeed(String(path.dropFirst(5)))
        case let size where size.hasPrefix("text:"):
            if let value = TextSize(rawValue: String(size.dropFirst(5))) { model.textSize = value } else { Self.log("unknown text size \(size)") }
        case "capture": capture("manual")
        case "refresh": Task { await model.refresh() }
        case let clock where clock.hasPrefix("clock:"): setClock(String(clock.dropFirst(6)))
        case "menu": openAndCaptureMenu()
        case let menu where menu.hasPrefix("menu:"): openAndCaptureMenu(submenu: String(menu.dropFirst(5)))
        case let menu where menu.hasPrefix("menu@"):
            // menu@<x>,<y>[:<item>]
            let rest = menu.dropFirst(5).split(separator: ":", maxSplits: 1).map(String.init)
            let xy = rest[0].split(separator: ",").compactMap { Double($0) }
            guard xy.count == 2 else { Self.log("bad point \(menu)"); break }
            openAndCaptureMenu(submenu: rest.count > 1 ? rest[1] : nil, at: NSPoint(x: xy[0], y: xy[1]))
        case let menu where menu.hasPrefix("menu-click@"):
            // menu-click@<x>,<y>[:<item>]
            let rest = menu.dropFirst(11).split(separator: ":", maxSplits: 1).map(String.init)
            let xy = rest[0].split(separator: ",").compactMap { Double($0) }
            guard xy.count == 2 else { Self.log("bad point \(menu)"); break }
            openAndCaptureMenu(at: NSPoint(x: xy[0], y: xy[1]), leftClick: true, choose: rest.count > 1 ? rest[1] : nil)
        case "about": showAndCaptureAbout()
        case "whats-new": model.showWhatsNew()
        case let seen where seen.hasPrefix("whats-new-seen:"):
            // Pretend this Mac last read the notes of this version ("none" forgets)
            let version = String(seen.dropFirst(15))
            model.setLastSeenWhatsNew(version == "none" ? nil : version)
        case "check-updates": checkForUpdatesAndCapture()
        case "windows": captureOtherWindows()
        case "focus":
            // Who has the keyboard: the app in front should stay in front, the
            // panel only key, and while searching, the field first responder.
            let editor = model.searchField?.currentEditor()
            Self.log("focus front=\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none") active=\(NSApp.isActive) panelKey=\(panel.isKeyWindow) searching=\(model.isSearching) query=\"\(model.searchQuery)\" section=\(model.searchSection ?? "all") fieldEditing=\(editor != nil && panel.firstResponder === editor) view=\(model.viewMode)")
        case "quit": NSApp.terminate(nil)
        case "bug-url": Self.log("bug-url \(AboutAndFeedback.bugReportURL(hasNotch: model.geometry.hasNotch)?.absoluteString ?? "none")")
        case let key where key.hasPrefix("key:"): press(String(key.dropFirst(4)))
        case "cmd:down": pressCommand(down: true)
        case "cmd:up": pressCommand(down: false)
        case let hold where hold.hasPrefix("key-hold:"): self.hold(String(hold.dropFirst(9)))
        case let click where click.hasPrefix("click:"): self.click(String(click.dropFirst(6)))
        case let drag where drag.hasPrefix("drag:"): self.drag(String(drag.dropFirst(5)))
        case let swipe where swipe.hasPrefix("swipe:"): self.swipe(String(swipe.dropFirst(6)))
        case let wheel where wheel.hasPrefix("wheel:"): self.wheel(String(wheel.dropFirst(6)))
        default: Self.log("unknown command \(command)")
        }
    }

    private static let keyCodes: [String: (UInt16, String)] = [
        "up": (126, "\u{F700}"), "down": (125, "\u{F701}"), "left": (123, "\u{F702}"), "right": (124, "\u{F703}"),
        "w": (13, "w"), "s": (1, "s"), "j": (38, "j"), "k": (40, "k"), "t": (17, "t"), "esc": (53, "\u{1B}"), "return": (36, "\r"), "space": (49, " "),
        "cmd-plus": (24, "="), "cmd-minus": (27, "-"), "cmd-f": (3, "f"),
        "cmd-1": (18, "1"), "cmd-2": (19, "2"), "cmd-3": (20, "3"), "cmd-4": (21, "4"), "cmd-5": (23, "5"),
        "cmd-6": (22, "6"), "cmd-7": (26, "7"), "cmd-8": (28, "8"), "cmd-9": (25, "9"),
    ]

    /// Shows the feed in this file as if it had just been fetched (for a new
    /// day arriving). The file must be inside the app's container.
    private func loadFeed(_ path: String) {
        do {
            model.show(try Feed.decode(Data(contentsOf: URL(fileURLWithPath: path))))
            Self.log("feed loaded \(path), latest \(model.feed?.latest.date ?? "none")")
        } catch {
            Self.log("feed \(path) failed: \(error)")
        }
    }

    /// The left ⌘ key pressed alone, or released, as a modifier change. Pressed,
    /// it captures once List's badges have had time to show.
    private func pressCommand(down: Bool) {
        guard let event = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: down ? .command : [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: panel.windowNumber, context: nil, characters: "",
                                           charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)
        else { return Self.log("couldn't make a ⌘ event") }
        NSApp.postEvent(event, atStart: false)
        guard down else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + ListShortcut.revealDelay + 0.3) { [weak self] in
            self?.capture("cmd-held")
        }
    }

    /// Pretends it's this time (ISO 8601, e.g. 2026-12-01T07:30:00+05:30) and
    /// re-evaluates the 9:00 AM release gate.
    private func setClock(_ text: String) {
        guard let date = ISO8601DateFormatter().date(from: text) else { return Self.log("bad clock \(text)") }
        model.now = { date }
        model.popIfDue()
        Self.log("clock \(date.formatted(.iso8601)), visibleLatest=\(model.feed?.latest.date ?? "none"), waiting=\(model.waitingStatus?.label ?? "none")")
    }

    /// A held key: one press, then the system's repeats, 30 a second, with a
    /// capture halfway through the repeats. `up` or `up,<repeats>` (12 by default).
    private func hold(_ spec: String) {
        let parts = spec.split(separator: ",").map(String.init)
        let repeats = max(parts.count > 1 ? Int(parts[1]) ?? 12 : 12, 1)
        press(parts[0])
        for index in 1...repeats {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 + Double(index - 1) / 30) { [weak self] in
                self?.press(parts[0], isARepeat: true)
                if index == (repeats + 1) / 2 { self?.capture("key-hold") }
            }
        }
    }

    private func press(_ name: String, isARepeat: Bool = false) {
        guard let (code, characters) = Self.keyCodes[name],
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: name.hasPrefix("cmd-") ? .command : [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: panel.windowNumber, context: nil, characters: characters,
                                           charactersIgnoringModifiers: characters, isARepeat: isARepeat, keyCode: code)
        else { return Self.log("unknown key \(name)") }
        NSApp.postEvent(event, atStart: false)
    }

    /// A left click on the panel: a press, then a release a moment later.
    private func click(_ point: String) {
        let parts = point.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2 else { return Self.log("click needs x,y") }
        let location = panelPoint(x: parts[0], y: parts[1])
        let post = { [panel] (type: NSEvent.EventType) in
            if let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        post(.leftMouseDown)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { post(.leftMouseUp) }
    }

    /// A press at x,y, a move of dy points (down is positive) over ms
    /// milliseconds, and a release: a mouse drag on the panel.
    private func drag(_ spec: String) {
        let parts = spec.split(separator: ",").compactMap { Double($0) }
        guard parts.count >= 3 else { return Self.log("drag needs x,y,dy") }
        let (x, y, dy) = (parts[0], parts[1], parts[2])
        let duration = (parts.count > 3 ? parts[3] : 300) / 1000
        let steps = 12
        let post = { [panel, weak self] (type: NSEvent.EventType, offset: Double) in
            guard let location = self?.panelPoint(x: x, y: y + offset) else { return }
            if let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
        post(.leftMouseDown, 0)
        for step in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + duration * Double(step) / Double(steps)) {
                post(.leftMouseDragged, dy * Double(step) / Double(steps))
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.02) { post(.leftMouseUp, dy) }
    }

    /// One trackpad swipe, as macOS sends it: the fingers move for about half a
    /// second, lift, and momentum carries on for a second and a half. "up"
    /// scrolls the content up (the next card), "flick" is a short quick one.
    /// "left" and "right" are the fingers moving sideways: right pushes the
    /// content right, bringing the older day.
    private func swipe(_ kind: String) {
        let sign: Double = kind == "down" || kind == "right" ? 1 : -1
        let sideways = kind == "left" || kind == "right"
        // (scroll phase, momentum phase, delta): CGScrollPhase began 1, changed 2,
        // ended 4; CGMomentumScrollPhase begin 1, continue 2, end 3.
        var events: [(scroll: Int64, momentum: Int64, delta: Double)] = []
        let flick = kind == "flick"
        events.append((1, 0, flick ? -6 : 4 * sign))
        for _ in 0..<(flick ? 1 : 30) { events.append((2, 0, flick ? -8 : 12 * sign)) }
        events.append((4, 0, 0))
        let coast = flick ? 40 : 90
        for step in 0..<coast {
            let speed: Double = flick ? Double(24 - step / 2) : Double(40 - step / 3)
            events.append((0, step == 0 ? 1 : 2, (flick ? -1 : sign) * speed))
        }
        events.append((0, 3, 0))
        for (index, event) in events.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016 * Double(index)) {
                guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: sideways ? 2 : 1, wheel1: sideways ? 0 : Int32(event.delta), wheel2: sideways ? Int32(event.delta) : 0, wheel3: 0) else { return }
                cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                cg.setIntegerValueField(.scrollWheelEventScrollPhase, value: event.scroll)
                cg.setIntegerValueField(.scrollWheelEventMomentumPhase, value: event.momentum)
                if let ns = NSEvent(cgEvent: cg) { NSApp.postEvent(ns, atStart: false) }
            }
        }
    }

    /// Five quick turns of a mouse wheel, 50 ms apart.
    private func wheel(_ direction: String) {
        for index in 0..<5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(index)) {
                guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: direction == "down" ? 1 : -1, wheel2: 0, wheel3: 0),
                      let ns = NSEvent(cgEvent: cg) else { return }
                NSApp.postEvent(ns, atStart: false)
            }
        }
    }

    /// A right-click in the middle of the panel. The menu runs its own event
    /// loop until it closes, so the capture and the close are set up first,
    /// on the menu's own start notification.
    private func openAndCaptureMenu(submenu: String? = nil, at point: NSPoint? = nil, leftClick: Bool = false, choose: String? = nil) {
        // Menus open on the main thread, and a nil queue calls back right there.
        menuObserver = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let menu = note.object as? NSMenu else { return }
                if let menuObserver = self.menuObserver { NotificationCenter.default.removeObserver(menuObserver) }
                self.menuObserver = nil
                Self.log("menu \(menu.items.map { $0.isSeparatorItem ? "---" : $0.title }.joined(separator: " | "))")
                self.openMenu = menu
                if let submenu {
                    // Type-select the item, then → opens its submenu.
                    let keys = submenu.map { (UInt16(0), String($0).lowercased()) } + [(UInt16(124), "\u{F703}")]
                    for (index, (code, characters)) in keys.enumerated() {
                        let timer = Timer(timeInterval: 0.3 + 0.08 * Double(index), repeats: false) { [panel = self.panel] _ in
                            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                            windowNumber: panel.windowNumber, context: nil, characters: characters,
                                                            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                                NSApp.postEvent(event, atStart: false)
                            }
                        }
                        RunLoop.main.add(timer, forMode: .common)
                    }
                }
                // .common, so it fires inside the menu's own event loop.
                let timer = Timer(timeInterval: submenu == nil ? 0.6 : 0.6 + 0.08 * Double(submenu!.count + 1) + 0.6, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated {
                        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
                        let menus = Self.ownWindows().filter { $0.layer == level }.map(\.number)
                        if menus.count > 1 {
                            self?.captureTogether("menu-\(submenu ?? "")", windows: menus)
                        } else if let number = menus.first {
                            self?.capture("menu", window: number)
                        }
                        if let choose, let panel = self?.panel, let menu = self?.openMenu,
                           let index = menu.items.filter({ !$0.isSeparatorItem }).firstIndex(where: { $0.title == choose }) {
                            // ↓ to the item (it skips separators), then Return chooses it.
                            Self.log("menu choose \(choose)")
                            let keys = Array(repeating: (UInt16(125), "\u{F701}"), count: index + 1) + [(UInt16(36), "\r")]
                            for (index, (code, characters)) in keys.enumerated() {
                                let timer = Timer(timeInterval: 0.08 * Double(index + 1), repeats: false) { _ in
                                    if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                    windowNumber: panel.windowNumber, context: nil, characters: characters,
                                                                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) {
                                        NSApp.postEvent(event, atStart: false)
                                    }
                                }
                                RunLoop.main.add(timer, forMode: .common)
                            }
                        } else {
                            self?.openMenu?.cancelTracking()
                        }
                        self?.openMenu = nil
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        // Points from the shape's top-left; by default, the middle of its top
        let location = point.map { panelPoint(x: $0.x, y: $0.y) } ?? panelPoint(x: shapeFrame().width / 2, y: 12)
        guard leftClick else {
            if let event = NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
            return
        }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                NSApp.postEvent(event, atStart: false)
            }
        }
    }

    private func checkForUpdatesAndCapture() {
        model.checkForUpdates()
        var ticks = 0
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                ticks += 1
                self?.captureOtherWindows()
                if ticks >= 10 { timer.invalidate() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func captureOtherWindows() {
        let windows = NSApp.windows.filter { $0.isVisible && $0 !== panel }
        if windows.isEmpty { Self.log("no other windows") }
        for window in windows {
            let f = window.frame
            let title = window.title.isEmpty ? "untitled" : window.title
            Self.log("other window title=\(title) frame=\(Int(f.origin.x)),\(Int(f.origin.y)) \(Int(f.width))x\(Int(f.height)) level=\(window.level.rawValue)")
            capture("window-\(title)", window: window.windowNumber)
        }
        if !windows.isEmpty {
            capture("panel-alongside")
        }
    }

    private func showAndCaptureAbout() {
        model.showAbout()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self, panel] in
            guard let about = NSApp.windows.first(where: { $0.isVisible && $0 !== panel }) else { return Self.log("no About window") }
            self?.capture("about", window: about.windowNumber)
        }
    }

    /// This app's on-screen windows, menus included (they aren't in NSApp.windows).
    private static func ownWindows() -> [(number: Int, layer: Int)] {
        let info = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let pid = Int(ProcessInfo.processInfo.processIdentifier)
        return info.compactMap { window in
            guard window[kCGWindowOwnerPID as String] as? Int == pid,
                  let number = window[kCGWindowNumber as String] as? Int,
                  let layer = window[kCGWindowLayer as String] as? Int else { return nil }
            return (number, layer)
        }
    }

    /// `CGWindowListCreateImage` is marked unavailable in the macOS 15 SDK in
    /// favour of ScreenCaptureKit, but still works, and an app may capture its
    /// own windows without Screen Recording permission. Debug-only, so it's
    /// looked up at runtime rather than pulling in ScreenCaptureKit.
    private typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    private static let createImage: CreateImage? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        return unsafeBitCast(symbol, to: CreateImage.self)
    }()

    /// `CGWindowListCreateImageFromArray`, looked up like `createImage`.
    private typealias CreateImageFromArray = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
    private static let createImageFromArray: CreateImageFromArray? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return nil }
        return unsafeBitCast(symbol, to: CreateImageFromArray.self)
    }()

    /// Several of this app's windows in one image, as they sit on screen: a
    /// menu with its submenu open.
    private func captureTogether(_ name: String, windows: [Int]) {
        guard let captureDir, let createImageFromArray = Self.createImageFromArray else { return }
        var ids = windows.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let array = CFArrayCreate(nil, &ids, ids.count, nil),
              let image = createImageFromArray(.null, array, 1 | 8)?.takeRetainedValue() else { return Self.log("couldn't capture \(name)") }
        counter += 1
        let file = captureDir.appendingPathComponent(String(format: "%02d-%@.png", counter, name))
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: file)
        Self.log("captured \(file.lastPathComponent) windows=\(windows.count)")
    }

    /// Logs, 0.8 s on, every gap of more than 20 ms in the main thread's run
    /// loop, from when it began, e.g. "main stalls: 0+38ms": frames an
    /// animation would have skipped.
    private func watchStalls() {
        let begin = ProcessInfo.processInfo.systemUptime
        var last = begin
        var gaps: [String] = []
        let watch = Timer(timeInterval: 0.002, repeats: true) { timer in
            let now = ProcessInfo.processInfo.systemUptime
            if now - last > 0.02 { gaps.append("\(Int((last - begin) * 1000))+\(Int((now - last) * 1000))ms") }
            last = now
            if now - begin > 0.8 {
                timer.invalidate()
                let report = gaps.isEmpty ? "none" : gaps.joined(separator: " ")
                MainActor.assumeIsolated { DebugHooks.log("main stalls: \(report)") }
            }
        }
        RunLoop.main.add(watch, forMode: .common)
    }

    /// Captures the screen around the panel as fast as it can for 0.8 s, off
    /// the main thread so the animation runs as it would: a motion seen frame
    /// by frame, panel and all, where it really is on screen.
    private func burst() {
        guard let captureDir, let createImage = Self.createImage, let screen = panel.screen else { return }
        let width: CGFloat = 800
        let rect = CGRect(x: screen.frame.midX - width / 2, y: 0, width: width, height: 700)
        let start = counter + 1
        counter += 1
        Thread.detachNewThread {
            var shots: [(Double, CGImage)] = []
            let begin = ProcessInfo.processInfo.systemUptime
            while ProcessInfo.processInfo.systemUptime - begin < 0.8 {
                // 1 << 0 = optionOnScreenOnly; 1 = boundsIgnoreFraming
                if let image = createImage(rect, 1 << 0, 0, 1)?.takeRetainedValue() {
                    shots.append((ProcessInfo.processInfo.systemUptime - begin, image))
                }
            }
            for (index, shot) in shots.enumerated() {
                let file = captureDir.appendingPathComponent(String(format: "burst%02d-%03d-%03dms.png", start, index, Int(shot.0 * 1000)))
                try? NSBitmapImageRep(cgImage: shot.1).representation(using: .png, properties: [:])?.write(to: file)
            }
            let count = shots.count
            DispatchQueue.main.async { DebugHooks.log("burst \(count) frames") }
        }
    }

    private func capture(_ name: String, window: Int? = nil) {
        guard let captureDir, let createImage = Self.createImage else { return }
        // .null bounds = the window's own bounds; the panel is cropped to the
        // shape drawn in it, in screen coordinates that run down from the top
        // of the main screen. 1<<3 = optionIncludingWindow;
        // 1|8 = boundsIgnoreFraming | bestResolution.
        var bounds = CGRect.null
        if window == nil, let top = NSScreen.screens.first?.frame.maxY {
            let shape = shapeFrame()
            bounds = CGRect(x: shape.minX, y: top - shape.maxY, width: shape.width, height: shape.height)
        }
        guard let image = createImage(bounds, 1 << 3, UInt32(window ?? panel.windowNumber), 1 | 8)?.takeRetainedValue() else { return }
        let rep = NSBitmapImageRep(cgImage: image)
        counter += 1
        let file = captureDir.appendingPathComponent(String(format: "%02d-%@.png", counter, name))
        try? rep.representation(using: .png, properties: [:])?.write(to: file)
        let frame = panel.frame
        Self.log("captured \(file.lastPathComponent) panel=\(Int(frame.origin.x)),\(Int(frame.origin.y)) \(Int(frame.width))x\(Int(frame.height)) key=\(panel.isKeyWindow) ignoresMouse=\(panel.ignoresMouseEvents) alpha=\(panel.alphaValue)")
    }
}
#else
@MainActor
final class DebugHooks {
    static func log(_ line: @autoclosure () -> String) {}
    static func installIfEnabled(model: NotchModel, panel: NSPanel, shapeFrame: @escaping () -> NSRect) -> DebugHooks? { nil }
}
#endif
