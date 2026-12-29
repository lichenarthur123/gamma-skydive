import AppKit
import ApplicationServices
import GammaSkydiveCore

/// Thin, fail-soft wrapper over the Accessibility API.
public struct AXNode {
    public let element: AXUIElement

    public init(_ element: AXUIElement) {
        self.element = element
    }

    public static func application(pid: pid_t) -> AXNode {
        AXNode(AXUIElementCreateApplication(pid))
    }

    public func attr(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return err == .success ? value : nil
    }

    public func string(_ name: String) -> String? {
        guard let v = attr(name) else { return nil }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    public var role: String { string(kAXRoleAttribute) ?? "" }
    public var subrole: String { string(kAXSubroleAttribute) ?? "" }
    public var title: String { string(kAXTitleAttribute) ?? "" }
    public var identifier: String { string(kAXIdentifierAttribute) ?? "" }
    public var label: String { string(kAXDescriptionAttribute) ?? "" }
    public var value: String? { string(kAXValueAttribute) }
    public var placeholder: String { string("AXPlaceholderValue") ?? "" }
    public var enabled: Bool { (attr(kAXEnabledAttribute) as? Bool) ?? true }

    public var pid: pid_t {
        var p: pid_t = 0
        AXUIElementGetPid(element, &p)
        return p
    }

    public var children: [AXNode] {
        guard let arr = attr(kAXChildrenAttribute) as? [AXUIElement] else { return [] }
        return arr.map(AXNode.init)
    }

    public var actions: [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success, let arr = names as? [String] else { return [] }
        return arr
    }

    public var frame: CGRect? {
        guard let p = attr(kAXPositionAttribute), let s = attr(kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &point)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }

    public func isSettable(_ name: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success && settable.boolValue
    }

    @discardableResult
    public func perform(_ action: String) -> Bool {
        AXUIElementPerformAction(element, action as CFString) == .success
    }

    @discardableResult
    public func set(_ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(element, name as CFString, value) == .success
    }

    public var focused: AXNode? {
        guard let v = attr(kAXFocusedUIElementAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXNode(v as! AXUIElement)
    }

    public var focusedWindow: AXNode? {
        guard let v = attr(kAXFocusedWindowAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXNode(v as! AXUIElement)
    }

    public var windows: [AXNode] {
        guard let arr = attr(kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return arr.map(AXNode.init)
    }

    public var allWindows: [AXNode] {
        // The focused window comes first so callers can walk it before any
        // background window; AXWindows order is not guaranteed to be z-order.
        var out: [AXNode] = []
        if let f = focusedWindow { out.append(f) }
        for w in windows where !out.contains(where: { CFEqual($0.element, w.element) }) {
            out.append(w)
        }
        return out
    }

    public var isText: Bool {
        ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(role)
    }

    public var isPressable: Bool {
        let normalized = ElementRole.normalize(role)
        return ElementRole.pressRoles.contains(normalized) || actions.contains(kAXPressAction)
    }

    public var isSecure: Bool {
        subrole == "AXSecureTextField" || role == "AXSecureTextField"
    }

    /// Descendant nodes that can represent a choice, with the label they show.
    public func optionNodes(depth: Int = 3) -> [(label: String, node: AXNode)] {
        guard depth > 0 else { return [] }
        var out: [(label: String, node: AXNode)] = []
        for child in children {
            if ["AXMenuItem", "AXCell", "AXRow", "AXRadioButton", "AXCheckBox"].contains(child.role) {
                let text = [child.title, child.label, child.value ?? ""]
                    .first(where: { !$0.isEmpty }) ?? child.inheritedLabel()
                if !text.isEmpty { out.append((text, child)) }
            }
            out.append(contentsOf: child.optionNodes(depth: depth - 1))
        }
        return out
    }

    /// Selects the option whose label matches (exact first, then contains).
    /// Returns nil on success, else the available labels for the error message.
    public func selectOption(_ label: String) -> String? {
        let wanted = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return "empty option" }

        if isSettable(kAXValueAttribute), set(kAXValueAttribute, label as CFString),
           (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == wanted
        {
            return nil
        }

        var options = optionNodes()
        var opened = false
        if options.isEmpty {
            // A closed popup often exposes its items only after being pressed.
            opened = perform(kAXPressAction)
            if opened { usleep(150_000) }
            options = optionNodes()
        }
        let hit = options.first { $0.label.lowercased() == wanted }
            ?? options.first { $0.label.lowercased().contains(wanted) }
        if let hit, hit.node.perform(kAXPressAction) { return nil }
        if opened { cancelMenu() }
        if options.isEmpty { return "no options found" }
        return options.map(\.label).prefix(8).joined(separator: " / ")
    }

    private func cancelMenu() {
        guard let focused = AXNode.application(pid: pid).focused,
              focused.actions.contains(kAXCancelAction)
        else { return }
        focused.perform(kAXCancelAction)
    }

    /// Rows and cells often expose no name of their own; the text lives one level down.
    public func inheritedLabel(depth: Int = 2) -> String {
        guard depth > 0 else { return "" }
        for child in children {
            let hit = [child.title, child.label, child.value ?? ""].first(where: { !$0.isEmpty }) ?? ""
            if !hit.isEmpty { return hit }
            let deeper = child.inheritedLabel(depth: depth - 1)
            if !deeper.isEmpty { return deeper }
        }
        return ""
    }

    public var summary: ElementSnapshot? {
        guard let f = frame else { return nil }
        let name = [title, label, identifier].first(where: { !$0.isEmpty }) ?? ""
        return ElementSnapshot(pid: pid, role: ElementRole.normalize(role), label: name,
                               box: [Double(f.minX), Double(f.minY), Double(f.width), Double(f.height)])
    }
}

public enum AXPermission {
    public static var trusted: Bool { AXIsProcessTrusted() }

    @discardableResult
    public static func check(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }
}

public enum Apps {
    public static func find(_ nameOrBundle: String) -> NSRunningApplication? {
        let q = nameOrBundle.lowercased()
        let apps = NSWorkspace.shared.runningApplications
        return apps.first { $0.bundleIdentifier?.lowercased() == q }
            ?? apps.first { $0.localizedName?.lowercased() == q }
            ?? apps.first { $0.executableURL?.lastPathComponent.lowercased() == q }
    }

    public static func frontmost(excluding pid: pid_t) -> NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != pid else { return nil }
        return app
    }

    public static var known: Set<String> {
        Set(NSWorkspace.shared.runningApplications.compactMap { $0.localizedName?.lowercased() })
    }
}

/// Reads the foreground app's accessibility tree into an element table.
public final class AXElementSource: ElementSource {
    /// Browsers whose chrome (tabs, bookmarks, address bar) would otherwise
    /// crowd out the page content of the element table.
    static let browserBundles: Set<String> = [
        "com.google.Chrome", "com.apple.Safari", "com.microsoft.edgemac",
        "com.brave.Browser", "com.vivaldi.Vivaldi", "company.thebrowser.Browser",
        "org.chromium.Chromium",
    ]

    public var targetApp: String?
    private let options: Config.AX
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private var nodes: [String: [Int: AXNode]] = [:]
    private var order: [String] = []
    /// PIDs whose enhanced accessibility flag this process already raised.
    private var enhancedPIDs: Set<pid_t> = []
    /// Apps/windows that exposed no controls; skip the tree walk for a while.
    private var noControlsUntil: [String: Double] = [:]
    private let lock = NSLock()

    public init(options: Config.AX) {
        self.options = options
    }

    public func node(table: String, n: Int) -> AXNode? {
        lock.lock(); defer { lock.unlock() }
        return nodes[table]?[n]
    }

    public func build(frame: Frame) -> ElementTable {
        let started = DispatchTime.now().uptimeNanoseconds
        let budget = UInt64(options.budgetMS) * 1_000_000
        func overBudget() -> Bool { DispatchTime.now().uptimeNanoseconds &- started > budget }

        guard let app = resolveApp() else { return empty(frame) }
        if enableEnhancedAccessibility(app) {
            // Chromium-based apps build their web tree asynchronously once the
            // flag flips; give it a beat before reading the first frame.
            usleep(300_000)
        }
        let root = AXNode.application(pid: app.processIdentifier)
        // Fail fast instead of blocking on a busy app.
        AXUIElementSetMessagingTimeout(root.element, 0.25)
        let focusedElement = root.focused

        var windows = root.allWindows
        var waits = 0
        // A just-launched app may have no window yet; retry briefly before giving up.
        while windows.isEmpty, waits < 3 {
            usleep(150_000)
            windows = root.allWindows
            waits += 1
        }
        var queue: [(AXNode, String)] = windows.map { ($0, $0.title) }
        if queue.isEmpty { queue.append((root, root.title)) }

        let focusedWindow = root.focusedWindow
        let focusedTitle = focusedWindow?.title ?? ""
        let hasFocusedWindow = focusedWindow != nil
        let cacheKey = "\(app.processIdentifier)|\(focusedTitle)"
        if options.noControlsTTLMS > 0, let until = noControlsUntil[cacheKey],
           Date().timeIntervalSince1970 < until
        {
            return empty(frame)
        }
        // Read the menu bar first with its own small budget: a heavy window
        // tree must not starve the app menu bar, and the rows are still
        // appended after window controls below.
        let menuDeadline = MenuBarElements.deadline(nowNanos: DispatchTime.now().uptimeNanoseconds)
        let menuRows = collectMenuBar(
            root: root, frame: frame,
            windowIndex: MenuBarElements.windowIndex(windowCount: queue.count),
            nodeBudget: MenuBarElements.nodeBudget(configuredMaxNodes: options.maxNodes),
            expired: { DispatchTime.now().uptimeNanoseconds >= menuDeadline })

        var found: [(Element, AXNode, Double, Int, Bool)] = []
        var seen = 0
        let webOnly = app.bundleIdentifier.map { AXElementSource.browserBundles.contains($0) } ?? false

        // Walk one window at a time, front to back. A single BFS across all
        // windows lets shallow toolbar rows from a background window crowd out
        // the icons the front window exposes deeper in its hierarchy.
        let windowLimit = options.maxElements * 2
        for (windowIndex, start) in queue.enumerated() {
            if seen >= options.maxNodes || overBudget() || found.count >= windowLimit { break }
            var windowQueue: [(AXNode, String, Bool)] = [(start.0, start.1, false)]
            var head = 0
            while head < windowQueue.count {
                if seen >= options.maxNodes || overBudget() || found.count >= windowLimit { break }
                let (node, windowTitle, inWeb) = windowQueue[head]
                head += 1
                seen += 1

                let secure = node.isSecure
                let nextTitle = node.role == "AXWindow" ? (node.title.isEmpty ? windowTitle : node.title) : windowTitle
                let childInWeb = inWeb || node.role == "AXWebArea"
                if !secure {
                    for child in node.children {
                        windowQueue.append((child, nextTitle, childInWeb))
                    }
                }
                if secure { continue }

                let normalized = ElementRole.normalize(node.role)
                let terminalText = normalized == "textarea" && windowIndex == 0
                    && app.bundleIdentifier == "com.apple.Terminal"
                guard let g = node.frame, g.width > 1, g.height > 1 else { continue }
                let shotMinX: Double
                let shotMinY: Double
                let shotMaxX: Double
                let shotMaxY: Double
                if terminalText {
                    // Terminal's AXTextArea covers the whole scrollback, so its
                    // frame extends far above the screen once output grows.
                    // Clip it to the visible display to keep the control usable.
                    let d = frame.mapping.display
                    shotMinX = max(Double(g.minX), d.x)
                    shotMinY = max(Double(g.minY), d.y)
                    shotMaxX = min(Double(g.maxX), d.x + d.widthPt - 0.5)
                    shotMaxY = min(Double(g.maxY), d.y + d.heightPt - 0.5)
                } else {
                    shotMinX = Double(g.minX)
                    shotMinY = Double(g.minY)
                    shotMaxX = Double(g.maxX)
                    shotMaxY = Double(g.maxY)
                }
                guard let min = frame.mapping.toShot(shotMinX, shotMinY),
                      let max = frame.mapping.toShot(shotMaxX, shotMaxY),
                      max.x > min.x, max.y > min.y
                else { continue }
                // Finder icon view exposes a file as AXImage (AXOpen, no AXPress);
                // without it the file never enters the table.
                let openable = normalized == "image"
                    && !(node.title.isEmpty && node.label.isEmpty)
                    && node.actions.contains { $0 == "AXOpen" || $0 == kAXPressAction }
                let interactive = openable
                    || ElementRole.pressRoles.contains(normalized)
                    || ElementRole.textRoles.contains(normalized)
                    || node.actions.contains(kAXPressAction)
                    || ["cell", "row", "slider", "tab", "menuitem", "text"].contains(normalized)
                guard interactive else { continue }

                let box = [Double(min.x), Double(min.y), Double(max.x - min.x), Double(max.y - min.y)]
                let center = [box[0] + box[2] / 2, box[1] + box[3] / 2]
                let name = [node.title, node.label, node.identifier].first(where: { !$0.isEmpty }) ?? ""
                let rawValue = secure ? "" : (node.value ?? "")
                let placeholder = ElementRole.textRoles.contains(normalized) ? node.placeholder : ""
                let shown = ElementRole.displayValue(rawValue, placeholder: placeholder)
                let value = terminalText
                    ? String(shown.suffix(4000)).trimmingCharacters(in: .whitespacesAndNewlines)
                    : String(shown.prefix(60))
                let focused = focusedElement.map { CFEqual($0.element, node.element) } ?? false
                let element = Element(
                    n: 0,
                    pid: node.pid,
                    role: normalized,
                    label: String(name.prefix(64)),
                    value: value,
                    box: box,
                    center: center,
                    enabled: node.enabled,
                    secure: secure,
                    window: String(nextTitle.prefix(64)),
                    focused: focused
                )
                found.append((element, node, box[2] * box[3], windowIndex, inWeb))
            }
        }

        // Browsers expose tabs, bookmarks and the address bar before the page
        // itself; keeping only the web area leaves the element budget to the
        // page controls the model actually needs. Apply that per window:
        // windows without a web area (native save/print panels, prompts) keep
        // their full tree, and background browser windows are dropped when the
        // focused window already produced elements.
        if webOnly {
            let webWindows = Set(found.filter { $0.4 }.map { $0.3 })
            var kept = found.filter { !webWindows.contains($0.3) || $0.4 }
            if hasFocusedWindow {
                let focused = kept.filter { $0.3 == 0 }
                if !focused.isEmpty { kept = focused }
            }
            if !kept.isEmpty { found = kept }
        }

        // The app menu bar is app-level and appended after window controls, so
        // it only spends leftover element quota and never changes the
        // noControls verdict below (which counts window elements only).
        let windowFoundCount = found.count
        let windowTruncated = seen >= options.maxNodes || overBudget()
        found.append(contentsOf: menuRows)

        found.sort { a, b in
            if a.3 != b.3 { return a.3 < b.3 }
            return a.2 > b.2
        }

        // Rows, cells and their text label all describe one control; keep the
        // most actionable copy before the element budget is spent.
        let keep = ElementCompaction.keep(found.map(\.0)).prefix(options.maxElements)

        var elements: [Element] = []
        var refs: [Int: AXNode] = [:]
        var windowByNumber: [Int: Int] = [:]
        for (index, i) in keep.enumerated() {
            var e = found[i].0
            e.n = index + 1
            elements.append(e)
            refs[e.n] = found[i].1
            windowByNumber[e.n] = found[i].3
        }

        // Fill empty labels for the elements that made the cut, within a small budget.
        let labelDeadline = DispatchTime.now().uptimeNanoseconds + 250_000_000
        for i in elements.indices where elements[i].label.isEmpty {
            if DispatchTime.now().uptimeNanoseconds > labelDeadline { break }
            guard let node = refs[elements[i].n] else { continue }
            let label = node.inheritedLabel()
            elements[i].label = String(label.prefix(64))
        }

        // Rows and cells inherit their label from a child, so they only look
        // like duplicates after the fill above. Collapse again and keep the
        // actionable node (a link over the cell wrapping it).
        let deduped = ElementCompaction.keep(elements).prefix(options.maxElements)
        var collapsed: [(Element, AXNode?, Int)] = []
        for old in deduped {
            let e = elements[old]
            collapsed.append((e, refs[e.n], windowByNumber[e.n] ?? 0))
        }

        // Number in reading order (window, row, column). Numbering by box area
        // made ids shift whenever a growing value crossed a button's area.
        let readingOrder = ElementReadingOrder.order(
            elements: collapsed.map(\.0), windowIndex: collapsed.map(\.2))
        var ordered: [Element] = []
        var orderedRefs: [Int: AXNode] = [:]
        for (index, i) in readingOrder.enumerated() {
            let item = collapsed[i]
            var e = item.0
            e.n = index + 1
            ordered.append(e)
            if let node = item.1 { orderedRefs[e.n] = node }
        }
        elements = ordered
        refs = orderedRefs

        let table = ElementTable(frameID: frame.id, builtAt: frame.ts, elements: elements)
        lock.lock()
        if nodes[table.id] == nil { order.append(table.id) }
        nodes[table.id] = refs
        while order.count > 8 {
            nodes.removeValue(forKey: order.removeFirst())
        }
        lock.unlock()
        updateNoControls(cacheKey, found: windowFoundCount, truncated: windowTruncated)
        return table
    }

    /// Reads the app's `AXMenuBar`: top-level `AXMenuBarItem`s plus the
    /// `AXMenuItem`s of any menu that is currently open (closed menus expose
    /// zero-size frames, and their `AXMenu` nodes are skipped before descending).
    private func collectMenuBar(
        root: AXNode, frame: Frame, windowIndex: Int, nodeBudget: Int,
        expired: () -> Bool
    ) -> [(Element, AXNode, Double, Int, Bool)] {
        guard nodeBudget > 0,
              let raw = root.attr(kAXMenuBarAttribute),
              CFGetTypeID(raw) == AXUIElementGetTypeID()
        else { return [] }
        let menuBar = AXNode(raw as! AXUIElement)
        var queue: [(AXNode, Int)] = menuBar.children.map { ($0, 0) }
        var head = 0
        var seen = 0
        var visited: [AXUIElement] = []
        var out: [(Element, AXNode, Double, Int, Bool)] = []
        while head < queue.count {
            if seen >= nodeBudget || expired() { break }
            let (node, depth) = queue[head]
            head += 1
            if visited.contains(where: { CFEqual($0, node.element) }) { continue }
            visited.append(node.element)
            seen += 1

            let normalized = ElementRole.normalize(node.role)
            let g = node.frame
            let validFrame = g.map { $0.width > 1 && $0.height > 1 } ?? false
            if MenuBarElements.isRowRole(normalized), validFrame, let g,
               let min = frame.mapping.toShot(Double(g.minX), Double(g.minY)),
               let max = frame.mapping.toShot(Double(g.maxX), Double(g.maxY)),
               max.x > min.x, max.y > min.y
            {
                let box = [Double(min.x), Double(min.y), Double(max.x - min.x), Double(max.y - min.y)]
                let label = [node.title, node.label].first(where: { !$0.isEmpty }) ?? ""
                if MenuBarElements.accepts(label: label, box: box) {
                    let center = [box[0] + box[2] / 2, box[1] + box[3] / 2]
                    let element = Element(
                        n: 0, pid: node.pid, role: normalized,
                        label: String(label.prefix(64)), value: "",
                        box: box, center: center, enabled: node.enabled,
                        secure: false, window: "", focused: false)
                    out.append((element, node, box[2] * box[3], windowIndex, false))
                }
            }
            if MenuBarElements.shouldDescend(
                normalizedRole: normalized, hasValidFrame: validFrame, depth: depth)
            {
                for child in node.children { queue.append((child, depth + 1)) }
            }
        }
        return out
    }

    /// Remembers "this window has no usable controls" so a canvas-like app does
    /// not burn `ax.budget_ms` on every step. A truncated walk proves nothing
    /// and therefore never caches.
    private func updateNoControls(_ key: String, found: Int, truncated: Bool) {
        guard options.noControlsTTLMS > 0 else { return }
        if found > 0 || truncated {
            noControlsUntil.removeValue(forKey: key)
            return
        }
        let now = Date().timeIntervalSince1970
        noControlsUntil = noControlsUntil.filter { $0.value > now }
        noControlsUntil[key] = now + Double(options.noControlsTTLMS) / 1000
    }

    /// Chromium-based apps (browsers, Electron clients) only populate their web
    /// accessibility tree after a client raises `AXEnhancedUserInterface`, the
    /// same application flag VoiceOver sets. Without it the table holds only
    /// native chrome and every web control is invisible to the model. Returns
    /// true when the flag was newly raised for this process.
    private func enableEnhancedAccessibility(_ app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        lock.lock()
        let first = enhancedPIDs.insert(pid).inserted
        lock.unlock()
        guard first else { return false }
        let root = AXNode.application(pid: pid)
        if (root.attr("AXEnhancedUserInterface") as? Bool) == true { return false }
        root.set("AXEnhancedUserInterface", kCFBooleanTrue)
        return true
    }

    private func resolveApp() -> NSRunningApplication? {
        if let name = targetApp, !name.isEmpty {
            return Apps.find(name)
        }
        // System-wide AX focus reflects the active app immediately; NSWorkspace's
        // frontmostApplication stays stale while the main run loop is blocked in
        // capture waits, which would pair a new frame with the old app's table.
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        if AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &focused) == .success,
           let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        {
            var pid: pid_t = 0
            AXUIElementGetPid(focused as! AXUIElement, &pid)
            if pid != ownPID, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated {
                return app
            }
        }
        return Apps.frontmost(excluding: ownPID)
    }

    private func empty(_ frame: Frame) -> ElementTable {
        ElementTable(frameID: frame.id, builtAt: frame.ts, elements: [])
    }
}
