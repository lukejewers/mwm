import Cocoa

struct BufferCandidate: Equatable {
    let pid: pid_t?
    let bundleID: String
    let name: String
    let slotName: String?
    let shortcutKey: String?
    let isRunning: Bool
    let isCurrent: Bool
    let appURL: URL?

    var badgeText: String {
        var parts: [String] = []
        if let slotName = slotName, !slotName.isEmpty,
           slotName.caseInsensitiveCompare(name) != .orderedSame {
            parts.append(slotName)
        }
        if let key = shortcutKey, !key.isEmpty {
            parts.append("⌃⌘\(key)")
        }
        if !isRunning {
            parts.append("launch")
        } else if isCurrent {
            parts.append("current")
        }
        return parts.joined(separator: "  ")
    }
}

enum BufferFilter {
    static func filter(_ candidates: [BufferCandidate], query: String) -> [BufferCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return candidates }
        let q = trimmed.lowercased()

        var scored: [(candidate: BufferCandidate, score: Int, originalIndex: Int)] = []
        scored.reserveCapacity(candidates.count)

        for (index, item) in candidates.enumerated() {
            var bestScore: Int?
            if let nameScore = matchScore(text: item.name.lowercased(), query: q) {
                bestScore = nameScore + 50
            }
            if let slot = item.slotName?.lowercased(),
               let slotScore = matchScore(text: slot, query: q) {
                bestScore = max(bestScore ?? Int.min, slotScore)
            }
            if let score = bestScore {
                scored.append((item, score, index))
            }
        }

        scored.sort {
            if $0.score != $1.score { return $0.score > $1.score }
            return $0.originalIndex < $1.originalIndex
        }
        return scored.map(\.candidate)
    }

    static func matchScore(text: String, query: String) -> Int? {
        if text == query { return 1000 }
        if text.hasPrefix(query) { return 500 - (text.count - query.count) }
        if let range = text.range(of: query) {
            let offset = text.distance(from: text.startIndex, to: range.lowerBound)
            let isWordStart = offset == 0 || text[text.index(before: range.lowerBound)] == " "
            return (isWordStart ? 350 : 250) - offset
        }

        // Case-insensitive subsequence fuzzy match
        var textIdx = text.startIndex
        var firstMatchOffset = -1
        var lastMatchOffset = -1
        var currentOffset = 0
        var consecutiveBonus = 0

        for ch in query {
            var found = false
            while textIdx < text.endIndex {
                if text[textIdx] == ch {
                    if firstMatchOffset < 0 { firstMatchOffset = currentOffset }
                    if lastMatchOffset >= 0 && currentOffset == lastMatchOffset + 1 {
                        consecutiveBonus += 8
                    }
                    lastMatchOffset = currentOffset
                    textIdx = text.index(after: textIdx)
                    currentOffset += 1
                    found = true
                    break
                }
                textIdx = text.index(after: textIdx)
                currentOffset += 1
            }
            if !found { return nil }
        }

        let span = max(0, lastMatchOffset - firstMatchOffset)
        return 100 + consecutiveBonus - span - firstMatchOffset
    }
}

private final class MinibufferPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class BufferSwitcherController: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let configStore: ConfigStore
    private let windowManager: WindowManager
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private var panel: MinibufferPanel?
    private var promptField: NSTextField?
    private var countLabel: NSTextField?
    private var tableView: NSTableView?
    private var scrollView: NSScrollView?
    private var keyMonitor: Any?

    private var previousApp: NSRunningApplication?
    private var allCandidates: [BufferCandidate] = []
    private var filteredCandidates: [BufferCandidate] = []
    private var iconCache: [String: NSImage] = [:]
    private var selectedIndex: Int = 0
    private var anchorBottomY: CGFloat = 0
    private var anchorCenterX: CGFloat = 0

    private static let panelWidth: CGFloat = 560
    private static let headerHeight: CGFloat = 40
    private static let listTopPadding: CGFloat = 6
    private static let rowHeight: CGFloat = 30
    private static let rowSpacing: CGFloat = 2
    private static let maxVisibleRows: Int = 8
    private static let bottomPadding: CGFloat = 8

    var isVisible: Bool {
        panel?.isVisible == true
    }

    init(configStore: ConfigStore, windowManager: WindowManager) {
        self.configStore = configStore
        self.windowManager = windowManager
        super.init()
    }

    func toggle() {
        if isVisible {
            cancel()
        } else {
            show()
        }
    }

    func show() {
        if isVisible {
            cancel()
            return
        }

        previousApp = NSWorkspace.shared.frontmostApplication
        allCandidates = buildCandidates()
        filteredCandidates = allCandidates
        selectedIndex = 0
        iconCache.removeAll()

        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        anchorCenterX = visibleFrame.midX
        anchorBottomY = visibleFrame.minY + max(64, round(visibleFrame.height * 0.08))

        let initialHeight = panelHeight(forRowCount: filteredCandidates.count)
        let frame = NSRect(
            x: anchorCenterX - Self.panelWidth / 2,
            y: anchorBottomY,
            width: Self.panelWidth,
            height: initialHeight
        )

        let panel = MinibufferPanel(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self

        let root = buildContentView(frame: NSRect(origin: .zero, size: frame.size))
        panel.contentView = root
        self.panel = panel

        reloadTable()
        installKeyMonitor()

        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        panel.makeKeyAndOrderFront(nil)
        if let field = promptField {
            panel.makeFirstResponder(field)
        }
    }

    func cancel() {
        let appToRestore = previousApp
        closePanel()
        if let app = appToRestore, app.processIdentifier != ownPID, !app.isTerminated {
            app.activate()
        }
    }

    private func acceptSelection() {
        guard selectedIndex >= 0, selectedIndex < filteredCandidates.count else {
            cancel()
            return
        }
        let chosen = filteredCandidates[selectedIndex]
        closePanel()
        windowManager.focusOrLaunch(pid: chosen.pid, bundleID: chosen.bundleID)
    }

    private func closePanel() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel = nil
        promptField = nil
        countLabel = nil
        tableView = nil
        scrollView = nil
        previousApp = nil
        allCandidates.removeAll()
        filteredCandidates.removeAll()
        iconCache.removeAll()
        selectedIndex = 0
    }

    // MARK: - Candidate Collection (MRU Order, Previous App First)

    func buildCandidates() -> [BufferCandidate] {
        let workspace = NSWorkspace.shared
        let frontPID = previousApp?.processIdentifier ?? workspace.frontmostApplication?.processIdentifier
        let slotsByBundle = Dictionary(
            configStore.config.appSlots.map { ($0.bundleID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var runningItems: [(candidate: BufferCandidate, rank: Int)] = []
        var seenBundles = Set<String>()

        for app in workspace.runningApplications {
            guard app.activationPolicy == .regular,
                  app.processIdentifier != ownPID,
                  !app.isTerminated else { continue }
            let bundleID = app.bundleIdentifier ?? ""
            if !bundleID.isEmpty {
                seenBundles.insert(bundleID)
            }
            let slot = bundleID.isEmpty ? nil : slotsByBundle[bundleID]
            let isCurrent = (app.processIdentifier == frontPID)
            let name = app.localizedName ?? slot?.name ?? (bundleID.isEmpty ? "App" : bundleID)

            // Order like Emacs switch-to-buffer:
            //   1. Previous MRU apps (most recent first, so RET immediately flips to previous app)
            //   2. Other running apps
            //   3. Currently focused app at the end of running apps
            let rank: Int
            if isCurrent {
                rank = 10_000
            } else if let mru = windowManager.mruRank(for: app.processIdentifier) {
                rank = mru
            } else {
                rank = 1_000
            }

            let candidate = BufferCandidate(
                pid: app.processIdentifier,
                bundleID: bundleID,
                name: name,
                slotName: slot?.name,
                shortcutKey: slot?.key,
                isRunning: true,
                isCurrent: isCurrent,
                appURL: app.bundleURL
            )
            runningItems.append((candidate, rank))
        }

        runningItems.sort {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            return $0.candidate.name.localizedCaseInsensitiveCompare($1.candidate.name) == .orderedAscending
        }

        var result = runningItems.map(\.candidate)

        // Append configured app slots that aren't currently running so they can be launched too.
        for slot in configStore.config.appSlots where !slot.bundleID.isEmpty && !seenBundles.contains(slot.bundleID) {
            let info = AppDiscovery.appInfo(forBundleID: slot.bundleID)
            result.append(BufferCandidate(
                pid: nil,
                bundleID: slot.bundleID,
                name: info.name,
                slotName: slot.name,
                shortcutKey: slot.key,
                isRunning: false,
                isCurrent: false,
                appURL: info.url
            ))
        }

        return result
    }

    // MARK: - View Construction

    private func buildContentView(frame: NSRect) -> NSView {
        let visual = NSVisualEffectView(frame: frame)
        visual.material = .hudWindow
        visual.blendingMode = .behindWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 10
        visual.layer?.masksToBounds = true
        visual.layer?.borderWidth = 1
        visual.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        visual.autoresizingMask = [.width, .height]

        // Prompt bar at top of minibuffer
        let promptLabel = NSTextField(labelWithString: "Switch to buffer:")
        promptLabel.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .medium)
        promptLabel.textColor = .secondaryLabelColor
        promptLabel.translatesAutoresizingMaskIntoConstraints = false
        promptLabel.setContentHuggingPriority(.required, for: .horizontal)

        let field = NSTextField()
        field.placeholderString = ""
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        field.textColor = .labelColor
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        self.promptField = field

        let count = NSTextField(labelWithString: "")
        count.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = .tertiaryLabelColor
        count.alignment = .right
        count.translatesAutoresizingMaskIntoConstraints = false
        count.setContentHuggingPriority(.required, for: .horizontal)
        self.countLabel = count

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        let table = NSTableView()
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = NSSize(width: 0, height: Self.rowSpacing)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.selectionHighlightStyle = .regular
        table.focusRingType = .none
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(tableClicked)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("buffer"))
        col.width = Self.panelWidth - 16
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        self.tableView = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        self.scrollView = scroll

        visual.addSubview(promptLabel)
        visual.addSubview(field)
        visual.addSubview(count)
        visual.addSubview(divider)
        visual.addSubview(scroll)

        NSLayoutConstraint.activate([
            promptLabel.leadingAnchor.constraint(equalTo: visual.leadingAnchor, constant: 14),
            promptLabel.topAnchor.constraint(equalTo: visual.topAnchor, constant: 11),

            field.leadingAnchor.constraint(equalTo: promptLabel.trailingAnchor, constant: 8),
            field.centerYAnchor.constraint(equalTo: promptLabel.centerYAnchor),
            field.trailingAnchor.constraint(equalTo: count.leadingAnchor, constant: -8),

            count.trailingAnchor.constraint(equalTo: visual.trailingAnchor, constant: -14),
            count.centerYAnchor.constraint(equalTo: promptLabel.centerYAnchor),

            divider.topAnchor.constraint(equalTo: visual.topAnchor, constant: Self.headerHeight),
            divider.leadingAnchor.constraint(equalTo: visual.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: visual.trailingAnchor),

            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor, constant: Self.listTopPadding),
            scroll.leadingAnchor.constraint(equalTo: visual.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: visual.trailingAnchor, constant: -6),
            scroll.bottomAnchor.constraint(equalTo: visual.bottomAnchor, constant: -Self.bottomPadding),
        ])

        return visual
    }

    private func panelHeight(forRowCount count: Int) -> CGFloat {
        let visibleRows = min(max(count, 1), Self.maxVisibleRows)
        let rowsHeight = CGFloat(visibleRows) * (Self.rowHeight + Self.rowSpacing)
        return Self.headerHeight + 1 + Self.listTopPadding + rowsHeight + Self.bottomPadding + 2
    }

    private func updatePanelSize() {
        guard let panel = panel else { return }
        let height = panelHeight(forRowCount: filteredCandidates.count)
        let newFrame = NSRect(
            x: anchorCenterX - Self.panelWidth / 2,
            y: anchorBottomY,
            width: Self.panelWidth,
            height: height
        )
        if abs(panel.frame.height - height) > 0.5 {
            panel.setFrame(newFrame, display: true)
        }
    }

    // MARK: - Keyboard Navigation (Emacs Minibuffer Style)

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, self.isVisible else { return event }
            return self.handleKeyEvent(event) ? nil : event
        }
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.control, .option, .command, .shift])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // C-g or Escape -> cancel
        if event.keyCode == 53 || (flags == .control && chars == "g") {
            cancel()
            return true
        }

        // Return / Enter / C-m / C-j -> accept
        if event.keyCode == 36 || event.keyCode == 76 || (flags == .control && (chars == "m" || chars == "j")) {
            acceptSelection()
            return true
        }

        // C-n / Down / Tab -> next candidate
        if event.keyCode == 125 || (flags == .control && chars == "n") || (event.keyCode == 48 && flags.isEmpty) {
            moveSelection(delta: 1)
            return true
        }

        // C-p / Up / Shift+Tab -> previous candidate
        if event.keyCode == 126 || (flags == .control && chars == "p") || (event.keyCode == 48 && flags == .shift) {
            moveSelection(delta: -1)
            return true
        }

        return false
    }

    private func moveSelection(delta: Int) {
        let count = filteredCandidates.count
        guard count > 0 else { return }
        selectedIndex = (selectedIndex + delta + count) % count
        tableView?.selectRowIndexes(IndexSet(integer: selectedIndex), byExtendingSelection: false)
        tableView?.scrollRowToVisible(selectedIndex)
        updateCountLabel()
    }

    // MARK: - NSTextFieldDelegate & Filtering

    func controlTextDidChange(_ obj: Notification) {
        let query = promptField?.stringValue ?? ""
        filteredCandidates = BufferFilter.filter(allCandidates, query: query)
        selectedIndex = 0
        reloadTable()
        updatePanelSize()
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        closePanel()
    }

    // MARK: - Table View

    private func reloadTable() {
        tableView?.reloadData()
        if !filteredCandidates.isEmpty {
            let clamped = min(selectedIndex, filteredCandidates.count - 1)
            selectedIndex = clamped
            tableView?.selectRowIndexes(IndexSet(integer: clamped), byExtendingSelection: false)
            tableView?.scrollRowToVisible(clamped)
        }
        updateCountLabel()
    }

    private func updateCountLabel() {
        let total = filteredCandidates.count
        if total == 0 {
            countLabel?.stringValue = "0/0"
        } else {
            countLabel?.stringValue = "\(selectedIndex + 1)/\(total)"
        }
    }

    @objc private func tableClicked() {
        guard let row = tableView?.clickedRow, row >= 0, row < filteredCandidates.count else { return }
        selectedIndex = row
        acceptSelection()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        max(filteredCandidates.count, 1)
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if filteredCandidates.isEmpty {
            let cell = NSTextField(labelWithString: "No matching buffers")
            cell.font = NSFont.systemFont(ofSize: 12)
            cell.textColor = .tertiaryLabelColor
            cell.alignment = .center
            return cell
        }

        let item = filteredCandidates[row]
        let identifier = NSUserInterfaceItemIdentifier("BufferRow")
        let cell = (tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView)
            ?? makeRowView(identifier: identifier)

        if let iconView = cell.imageView {
            iconView.image = icon(for: item)
            iconView.alphaValue = item.isRunning ? 1.0 : 0.65
        }
        if let nameField = cell.textField {
            nameField.stringValue = item.name
            nameField.textColor = item.isRunning ? .labelColor : .secondaryLabelColor
        }
        if let badgeField = cell.viewWithTag(42) as? NSTextField {
            badgeField.stringValue = item.badgeText
        }
        return cell
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        !filteredCandidates.isEmpty
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard let row = tableView?.selectedRow, row >= 0, row < filteredCandidates.count else { return }
        selectedIndex = row
        updateCountLabel()
    }

    private func makeRowView(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(iconView)
        cell.imageView = iconView

        let nameField = NSTextField(labelWithString: "")
        nameField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        nameField.lineBreakMode = .byTruncatingTail
        nameField.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(nameField)
        cell.textField = nameField

        let badgeField = NSTextField(labelWithString: "")
        badgeField.tag = 42
        badgeField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        badgeField.textColor = .secondaryLabelColor
        badgeField.alignment = .right
        badgeField.translatesAutoresizingMaskIntoConstraints = false
        badgeField.setContentHuggingPriority(.required, for: .horizontal)
        cell.addSubview(badgeField)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            nameField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 9),
            nameField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            nameField.trailingAnchor.constraint(lessThanOrEqualTo: badgeField.leadingAnchor, constant: -10),

            badgeField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            badgeField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])

        return cell
    }

    private func icon(for item: BufferCandidate) -> NSImage {
        let cacheKey = item.bundleID.isEmpty ? item.name : item.bundleID
        if let cached = iconCache[cacheKey] {
            return cached
        }
        let img: NSImage
        if let url = item.appURL {
            let raw = NSWorkspace.shared.icon(forFile: url.path)
            img = (raw.copy() as? NSImage) ?? raw
        } else {
            img = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
                ?? NSWorkspace.shared.icon(for: .applicationBundle)
        }
        img.size = NSSize(width: 18, height: 18)
        iconCache[cacheKey] = img
        return img
    }
}
