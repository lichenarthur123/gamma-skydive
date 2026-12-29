import Foundation

/// Accessibility roles, normalized to the vocabulary the model sees.
public enum ElementRole {
    public static let textRoles: Set<String> = ["textfield", "textarea", "searchfield", "combobox"]
    public static let focusRoles: Set<String> = textRoles.union(["cell"])
    public static let pressRoles: Set<String> = [
        "button", "checkbox", "radio", "menuitem", "menubutton", "popup", "link",
        "disclosure", "menubaritem", "tab",
    ]

    public static func normalize(_ axRole: String) -> String {
        switch axRole {
        case "AXButton": return "button"
        case "AXTextField": return "textfield"
        case "AXTextArea": return "textarea"
        case "AXSearchField": return "searchfield"
        case "AXComboBox": return "combobox"
        case "AXMenuItem": return "menuitem"
        case "AXMenuButton": return "menubutton"
        case "AXPopUpButton": return "popup"
        case "AXLink": return "link"
        case "AXCheckBox": return "checkbox"
        case "AXRadioButton": return "radio"
        case "AXDisclosureTriangle": return "disclosure"
        case "AXMenuBarItem": return "menubaritem"
        case "AXTab": return "tab"
        case "AXCell": return "cell"
        case "AXRow": return "row"
        case "AXWindow": return "window"
        case "AXScrollArea": return "scrollarea"
        case "AXGroup": return "group"
        case "AXStaticText": return "text"
        default:
            var s = axRole.hasPrefix("AX") ? String(axRole.dropFirst(2)) : axRole
            s = s.lowercased()
            return s.isEmpty ? "unknown" : s
        }
    }

    static let placeholderFillers = CharacterSet(charactersIn: " \u{200B}\u{200C}\u{200D}\u{FEFF}")

    /// Web text inputs may report their placeholder through `AXValue`; strip
    /// the placeholder copies (and zero-width padding) so the table and
    /// `type #N` see only real input content.
    public static func displayValue(_ raw: String, placeholder: String) -> String {
        guard !placeholder.isEmpty else { return raw }
        var s = raw
        while s.hasPrefix(placeholder) {
            s.removeFirst(placeholder.count)
            s = String(s.drop(while: { ch in ch.unicodeScalars.allSatisfy { placeholderFillers.contains($0) } }))
        }
        return s
    }
}

/// One interactive element on screen, bound to the frame it was read from.
public struct Element: Equatable, Sendable {
    public var n: Int
    public var pid: Int32
    public var role: String
    public var label: String
    public var value: String
    /// Frame pixel box `[x, y, w, h]`.
    public var box: [Double]
    /// Frame pixel center `[x, y]`.
    public var center: [Double]
    public var enabled: Bool
    public var secure: Bool
    public var window: String
    public var focused: Bool

    public init(n: Int, pid: Int32, role: String, label: String, value: String, box: [Double],
                center: [Double], enabled: Bool, secure: Bool, window: String, focused: Bool = false)
    {
        self.n = n
        self.pid = pid
        self.role = role
        self.label = label
        self.value = value
        self.box = box
        self.center = center
        self.enabled = enabled
        self.secure = secure
        self.window = window
        self.focused = focused
    }

    public var snapshot: ElementSnapshot {
        ElementSnapshot(pid: pid, role: role, label: label, box: box)
    }

    /// One wire line, per `docs/client-skeleton.md` §7.4.
    public var wireLine: String {
        var s = "#\(n) \(role)"
        if !label.isEmpty { s += " \"\(Self.escape(label))\"" }
        if !value.isEmpty { s += " = \"\(Self.escape(value))\"" }
        if !enabled { s += " (disabled)" }
        if focused { s += " (focused)" }
        s += " @\(Int(center[0].rounded())),\(Int(center[1].rounded()))"
        return s
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
    }
}

/// Collapses the same control exposed several times.
///
/// AppKit sidebars render one item as `row` + `cell` + static `text`, all with
/// one label and one box. Left alone they spend a third of `ax.max_elements`
/// on echoes and push real content out of the table.
public enum ElementCompaction {
    /// Indices of `elements` to keep, in their original order.
    public static func keep(_ elements: [Element]) -> [Int] {
        var kept: [Int] = []
        var buckets: [String: [Int]] = [:]
        for (i, e) in elements.enumerated() {
            let key = labelKey(e)
            guard !key.isEmpty else { kept.append(i); continue }
            let slots = buckets[key] ?? []
            if let slot = slots.firstIndex(where: { duplicate(elements[kept[$0]], e) }) {
                let base = kept[slots[slot]]
                if preference(e) > preference(elements[base]) { kept[slots[slot]] = i }
                continue
            }
            buckets[key, default: []].append(kept.count)
            kept.append(i)
        }
        return kept
    }

    /// The label a control is recognised by; static text carries it in `value`.
    static func labelKey(_ e: Element) -> String {
        [e.label, e.value]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .first(where: { !$0.isEmpty }) ?? ""
    }

    /// Same label and the smaller box is at least 80% covered by the other.
    public static func duplicate(_ a: Element, _ b: Element) -> Bool {
        guard a.box.count == 4, b.box.count == 4,
              labelKey(a) == labelKey(b)
        else { return false }
        let overlapX = max(0, min(a.box[0] + a.box[2], b.box[0] + b.box[2]) - max(a.box[0], b.box[0]))
        let overlapY = max(0, min(a.box[1] + a.box[3], b.box[1] + b.box[3]) - max(a.box[1], b.box[1]))
        let smaller = min(a.box[2] * a.box[3], b.box[2] * b.box[3])
        guard smaller > 0 else { return false }
        return overlapX * overlapY / smaller >= 0.8
    }

    /// A directly usable control beats the container that wraps it.
    static func preference(_ e: Element) -> Int {
        switch e.role {
        case "textfield", "textarea", "searchfield", "combobox", "button", "checkbox",
             "radio", "popup", "menubutton", "menuitem", "menubaritem", "tab", "link",
             "slider", "colorwell":
            return 8
        case "cell": return 6
        case "row": return 4
        default: return 2
        }
    }
}

/// Pure rules for the application menu bar rows `AXElementSource.build`
/// appends after window controls (see `docs/client-skeleton.md` §4.2).
public enum MenuBarElements {
    /// Menu subtree depth cap: top-level bar item (0) → menu (1) → item (2)
    /// → submenu (3) → item (4), and so on up to this depth.
    public static let maxDepth = 6
    /// Independent time budget for the menu bar walk, not shared with the
    /// window walk, so a slow window tree cannot starve the menu bar.
    public static let budgetMS = 100
    /// Independent node cap for the menu bar walk; still bounded by
    /// `ax.max_nodes` when that is configured smaller.
    public static let maxNodes = 400

    /// Menu bar node budget: independent of how many nodes the window walk
    /// already consumed, but never above the configured `ax.max_nodes`.
    public static func nodeBudget(configuredMaxNodes: Int) -> Int {
        max(0, min(configuredMaxNodes, maxNodes))
    }

    /// Deadline for a menu bar walk that starts at `nowNanos`, with a fresh
    /// budget unaffected by elapsed window-walk time.
    public static func deadline(nowNanos: UInt64) -> UInt64 {
        nowNanos &+ UInt64(max(0, budgetMS)) * 1_000_000
    }

    /// Whether a normalized role is emitted as a menu row.
    public static func isRowRole(_ normalizedRole: String) -> Bool {
        normalizedRole == "menubaritem" || normalizedRole == "menuitem"
    }

    /// Whether the walk descends into a menu node. Closed `AXMenu` nodes have
    /// no visible frame and are skipped before their items are read; open
    /// menus expose a real frame and their rows are collected.
    public static func shouldDescend(normalizedRole: String, hasValidFrame: Bool, depth: Int) -> Bool {
        guard depth < maxDepth else { return false }
        if normalizedRole == "menu" { return hasValidFrame }
        return normalizedRole == "menubar" || isRowRole(normalizedRole)
    }

    /// A menu row needs a mapped box inside the shot and a non-empty label;
    /// separators and hidden rows carry neither.
    public static func accepts(label: String, box: [Double]?) -> Bool {
        guard !label.isEmpty, let box, box.count == 4 else { return false }
        return box[2] > 0 && box[3] > 0
    }

    /// Window index shared by menu rows; strictly after every window index
    /// `0..<windowCount`, so they sort and trim after window controls.
    public static func windowIndex(windowCount: Int) -> Int {
        max(0, windowCount)
    }
}

/// Final numbering order of the element table.
public enum ElementReadingOrder {
    /// Indices of `elements` ordered by window index, then reading order
    /// (row bucket, x, area descending, role, label, original order).
    public static func order(elements: [Element], windowIndex: [Int]) -> [Int] {
        func boxValue(_ e: Element, _ i: Int) -> Double { i < e.box.count ? e.box[i] : 0 }
        return elements.indices.sorted { i, j in
            let a = elements[i], b = elements[j]
            let wa = i < windowIndex.count ? windowIndex[i] : 0
            let wb = j < windowIndex.count ? windowIndex[j] : 0
            if wa != wb { return wa < wb }
            let ra = Int((boxValue(a, 1) / 8).rounded(.down))
            let rb = Int((boxValue(b, 1) / 8).rounded(.down))
            if ra != rb { return ra < rb }
            let ax = boxValue(a, 0), bx = boxValue(b, 0)
            if ax != bx { return ax < bx }
            let aa = boxValue(a, 2) * boxValue(a, 3), ba = boxValue(b, 2) * boxValue(b, 3)
            if aa != ba { return aa > ba }
            if a.role != b.role { return a.role < b.role }
            if a.label != b.label { return a.label < b.label }
            return i < j
        }
    }
}

public struct ElementSnapshot: Equatable, Sendable {
    public var pid: Int32
    public var role: String
    public var label: String
    public var box: [Double]

    public init(pid: Int32, role: String, label: String, box: [Double]) {
        self.pid = pid
        self.role = role
        self.label = label
        self.box = box
    }
}

public enum ElementCheck {
    /// Nil when `now` still matches `expected`, else the reason it does not.
    public static func changed(expected: ElementSnapshot, now: ElementSnapshot?) -> String? {
        guard let now else { return "element gone" }
        guard now.pid == expected.pid else { return "pid changed" }
        guard now.role == expected.role else { return "role changed" }
        // An empty label means "not read yet", not "different".
        if !now.label.isEmpty, !expected.label.isEmpty, now.label != expected.label {
            return "label changed"
        }
        guard now.box.count == 4, expected.box.count == 4 else { return "box unknown" }
        for i in 0..<4 where abs(now.box[i] - expected.box[i]) > 1.0 {
            return "box moved"
        }
        return nil
    }
}

/// The element table of exactly one frame.
public struct ElementTable: Sendable {
    public var id: String
    public var frameID: String
    public var builtAt: Double
    public var elements: [Element]
    private var byNumber: [Int: Element]

    public init(frameID: String, builtAt: Double, elements: [Element]) {
        self.id = "t_\(frameID)"
        self.frameID = frameID
        self.builtAt = builtAt
        self.elements = elements
        var index: [Int: Element] = [:]
        for e in elements { index[e.n] = e }
        self.byNumber = index
    }

    public func resolve(_ n: Int) -> Element? {
        byNumber[n]
    }

    public var wireLines: [String] { elements.map(\.wireLine) }

    public var secureNumbers: Set<Int> {
        Set(elements.filter(\.secure).map(\.n))
    }
}
