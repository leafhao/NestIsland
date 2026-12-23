import AppKit

/// WindowServer reports exactly maxY when the pointer is against the upper edge.
struct HoverArea {
    static func contains(_ p: NSPoint, frame: NSRect, expanded: Bool) -> Bool {
        let apron: CGFloat = expanded ? 6 : 4
        return p.x >= frame.minX && p.x < frame.maxX && p.y >= frame.minY - apron && p.y <= frame.maxY
    }
}

extension App {
    func listenForMotion() {
        guard !testing, motion.isEmpty else { return }
        let types: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .otherMouseDragged]
        if let local = NSEvent.addLocalMonitorForEvents(matching: types, handler: { [weak self] event in
            self?.pointerMoved()
            return event
        }) { motion.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: types, handler: { [weak self] _ in
            self?.pointerMoved()
        }) { motion.append(global) }
        pointerMoved()
    }
    func stopMotion() {
        motion.forEach(NSEvent.removeMonitor)
        motion.removeAll()
        pending?.cancel(); pending=nil
        wasInside=nil; suppressed=false
    }
    func insideIsland() -> Bool {
        var frame=panel.frame
        if !state.expanded {
            frame=compactFrame
        }
        return HoverArea.contains(NSEvent.mouseLocation,frame:frame,expanded:state.expanded)
    }
    func pointerMoved(force: Bool = false) {
        guard !testing, panel.isVisible else { return }
        let inside=insideIsland()
        if !inside { suppressed=false }
        guard force || wasInside != inside else { return }
        wasInside=inside
        pending?.cancel(); pending=nil
        guard !suppressed, inside != state.expanded else { return }
        let job=DispatchWorkItem { [weak self] in
            guard let self, self.panel.isVisible, self.insideIsland() == inside else { return }
            if inside { self.expand() }
            else if !self.state.targeting { self.collapse() }
        }
        pending=job
        DispatchQueue.main.asyncAfter(deadline:.now()+(inside ? 0.16 : 0.32),execute:job)
    }
}
