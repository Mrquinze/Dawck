import AppKit

enum DockPasteboard {
    static let tileType = NSPasteboard.PasteboardType("com.matanlevi.dawck.tile")
}

// MARK: Dragging tiles out (reordering, removing)

extension DockView: NSDraggingSource {
    func beginTileDrag(id: UUID, event: NSEvent) {
        guard let tile = tiles[id], let rect = visualRect(of: id) else { return }
        let item = NSPasteboardItem()
        item.setString(id.uuidString, forType: DockPasteboard.tileType)
        // Apps and files can also be dropped on Finder or other apps.
        if tile.model.item.kind == .file, !tile.model.item.path.isEmpty {
            item.setString(URL(fileURLWithPath: tile.model.item.path).absoluteString, forType: .fileURL)
        }
        let dragItem = NSDraggingItem(pasteboardWriter: item)
        dragItem.setDraggingFrame(rect, contents: tile.currentImage.map { NSImage(cgImage: $0, size: rect.size) })
        draggingID = id
        delegate?.dockView(self, hover: nil, screenRect: nil)
        layoutTilesNow()
        let session = beginDraggingSession(with: [dragItem], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = false
        session.draggingFormation = .none
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : [.copy, .delete]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let id = draggingID
        draggingID = nil
        setInsertion(nil)
        showDropRing(false)
        // Dragged off the dock and let go over nothing: take it off, with the
        // same puff of smoke the real Dock uses — only while editing, or when
        // the dock is unlocked.
        let outside = window.map { !$0.frame.insetBy(dx: -8, dy: -8).contains(screenPoint) } ?? true
        if operation.isEmpty || operation == .delete, outside, let id, canReorder {
            NSAnimationEffect.disappearingItemDefault.show(centeredAt: screenPoint, size: NSSize(width: 48, height: 48))
            delegate?.dockView(self, remove: id)
        }
        apply(model: model, metrics: metrics)
    }
}

// MARK: Dropping onto the dock

extension DockView {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrag(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { updateDrag(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { clearDragFeedback() }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { currentIntent != nil }
    override func concludeDragOperation(_ sender: NSDraggingInfo?) { clearDragFeedback() }

    private func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return Array((urls ?? []).prefix(200))
    }

    /// A web address dragged from a browser's address bar.
    private func webURL(from pasteboard: NSPasteboard) -> URL? {
        guard let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else { return nil }
        return urls.first { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
    }

    private func clearDragFeedback() {
        currentIntent = nil
        highlightTile(nil)
        setInsertion(nil)
        showDropRing(false)
    }

    private func updateDrag(_ sender: NSDraggingInfo) -> NSDragOperation {
        let p = convert(sender.draggingLocation, from: nil)
        let pasteboard = sender.draggingPasteboard

        // Rearranging this dock's own tiles. (A tile from another dock falls
        // through and is pinned here like any file.)
        if let raw = pasteboard.string(forType: DockPasteboard.tileType), let id = UUID(uuidString: raw),
           model.tiles.contains(where: { $0.id == id }) {
            guard canReorder else {
                clearDragFeedback()
                return []
            }
            let index = insertionIndexForDrag(at: p)
            setInsertion(index)
            highlightTile(nil)
            currentIntent = .reorder(tile: id, index: index)
            return .move
        }

        let urls = fileURLs(from: pasteboard)
        if urls.isEmpty {
            // A link from a browser pins as a website.
            guard webURL(from: pasteboard) != nil, canPin else { clearDragFeedback(); return [] }
            let index = insertionIndexForDrag(at: p)
            setInsertion(index)
            currentIntent = .pin(index: index)
            return .copy
        }

        if let hit = tileID(at: p), let tile = tiles[hit] {
            let item = tile.model.item
            var intent: DropIntent?
            switch item.kind {
            case .file:
                if item.isApp { intent = .open(tile: hit) } else if item.isDirectory { intent = .moveInto(tile: hit) }
            case .tray, .group: intent = .stash(tile: hit)
            case .trash: intent = .trash
            default: break
            }
            if let intent {
                currentIntent = intent
                highlightTile(hit)
                setInsertion(nil)
                showDropRing(false)
                switch intent {
                case .moveInto: return NSEvent.modifierFlags.contains(.option) ? .copy : .move
                case .trash: return .move
                default: return .copy
                }
            }
        }

        if canPin {
            let index = insertionIndexForDrag(at: p)
            setInsertion(index)
            highlightTile(nil)
            showDropRing(model.tiles.isEmpty)
            currentIntent = .pin(index: index)
            return .copy
        }
        clearDragFeedback()
        return []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { clearDragFeedback() }
        guard let intent = currentIntent, let delegate else { return false }
        if case .reorder = intent { return delegate.dockView(self, perform: intent, urls: [], copy: false) }
        var urls = fileURLs(from: sender.draggingPasteboard)
        if urls.isEmpty, let web = webURL(from: sender.draggingPasteboard) { urls = [web] }
        guard !urls.isEmpty else { return false }
        return delegate.dockView(self, perform: intent, urls: urls, copy: NSEvent.modifierFlags.contains(.option))
    }
}
