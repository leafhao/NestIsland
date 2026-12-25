import AppKit
import QuartzCore

enum HoverSpeed: String, CaseIterable {
    case quick, natural, gentle
    var title: String {
        switch self { case .quick: return "轻快"; case .natural: return "自然"; case .gentle: return "舒缓" }
    }
    var dwell: TimeInterval {
        switch self { case .quick: return 0.13; case .natural: return 0.21; case .gentle: return 0.30 }
    }
    var opening: TimeInterval {
        switch self { case .quick: return 0.29; case .natural: return 0.39; case .gentle: return 0.49 }
    }
    var closing: TimeInterval { opening * 0.68 }
}

/// WindowServer reports exactly maxY when the pointer is against the upper edge.
struct HoverArea {
    static func contains(_ p: NSPoint, frame: NSRect, expanded: Bool) -> Bool {
        let side: CGFloat = expanded ? 10 : 0
        let apron: CGFloat = expanded ? 10 : 4
        return p.x >= frame.minX-side && p.x < frame.maxX+side && p.y >= frame.minY-apron && p.y <= frame.maxY
    }
}

/// Interpolate both edges independently so an asymmetric compact island stays
/// aligned with the physical notch. All frames share the same top edge.
struct PanelTransition {
    let from, to: NSRect
    let duration: TimeInterval
    let spring: Bool
    var lastTick: TimeInterval
    private(set) var elapsed: TimeInterval = 0

    // Skip time spent waiting for WindowServer rather than jumping across
    // a large part of the animation after a busy frame.
    mutating func advance(to timestamp:TimeInterval) -> NSRect {
        elapsed += min(1.0/40,max(0,timestamp-lastTick))
        lastTick=timestamp
        return frame(at:elapsed)
    }

    func frame(at time: TimeInterval) -> NSRect {
        if time >= duration { return to }
        if time <= 0 { return from }
        let t = time/duration
        // One small overshoot on opening. Closing and the hover hint never overshoot.
        let progress = spring
            ? 1 - exp(-6.2*t)*(cos(4.5*t) + (6.2/4.5)*sin(4.5*t))
            : t*t*(3-2*t)
        // Give the controls room before revealing them. Reverse that order on close.
        let horizontal = spring ? progress*(2-progress) : progress*progress
        func edge(_ a:CGFloat,_ b:CGFloat) -> CGFloat { (a+(b-a)*horizontal).rounded() }
        let left=edge(from.minX,to.minX)
        let height=(from.height+(to.height-from.height)*progress).rounded()
        return NSRect(x:left,y:to.maxY-height,width:edge(from.maxX,to.maxX)-left,height:height)
    }
}

extension App {
    var expandedFrame: NSRect {
        let height=state.cutHeight+state.sectionHeight(for:player.song)
        return NSRect(x:round(mid-state.openWidth/2),y:top-height,width:ceil(state.openWidth),height:height)
    }

    func stopTransition() {
        displayLink?.invalidate()
        displayLink=nil
        transition=nil
    }

    func resize(to target:NSRect, duration:TimeInterval, spring:Bool = false) {
        guard panel.isVisible else {return}
        if transition?.to == target {return}
        let current=panel.frame
        stopTransition()
        guard !state.reduce, current != target, duration>0 else {
            if current != target {panel.setFrame(target,display:true)}
            return
        }
        transition=PanelTransition(from:current,to:target,duration:duration,spring:spring,lastTick:CACurrentMediaTime())
        let link=panel.displayLink(target:self,selector:#selector(stepPanel(_:)))
        displayLink=link
        link.add(to:.main,forMode:.common)
    }

    @objc private func stepPanel(_ link:CADisplayLink) {
        guard link === displayLink, let frame=transition?.advance(to:link.targetTimestamp) else {return}
        if let transition, transition.elapsed >= transition.duration {stopTransition()}
        if panel.frame != frame {panel.setFrame(frame,display:true)}
    }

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

    func cancelHover() {
        pending?.cancel(); pending=nil
        hint?.cancel(); hint=nil
    }

    func stopMotion() {
        motion.forEach(NSEvent.removeMonitor)
        motion.removeAll()
        cancelHover()
        stopTransition()
        wasInside=nil; suppressed=false
    }

    func insideIsland() -> Bool {
        // Use stable targets, so a moving edge cannot trigger its own exit.
        HoverArea.contains(NSEvent.mouseLocation,frame:state.expanded ? expandedFrame : (!state.hasNotice ? compactFrame : noticeFrame),expanded:state.expanded)
    }

    // SwiftUI enter/exit events can be lost as the nonactivating panel
    // resizes. Use the same mouse stream as island expansion and test
    // against measured button bounds, excluding the switches below them.
    private func chartAtPointer() -> ResourceKind? {
        guard state.expanded,!state.tray,!state.targeting,!state.showDevice,!state.showAudio else {return nil}
        let mouse=NSEvent.mouseLocation
        let point=CGPoint(x:mouse.x-expandedFrame.minX,y:top-mouse.y)
        return state.chartFrames.first{$0.value.contains(point)}?.key
    }
    private func updateRanking() {
        let target=chartAtPointer()
        guard target != state.rankTarget else {return}
        state.stopRanking()
        guard let target else {return}
        state.rankTarget=target
        let job=DispatchWorkItem { [weak self] in
            guard let self,self.state.rankTarget==target else {return}
            guard self.chartAtPointer()==target else {self.state.stopRanking();return}
            self.state.ranking=target
        }
        state.dwell=job
        DispatchQueue.main.asyncAfter(deadline:.now()+0.42,execute:job)
    }

    func pointerMoved(force: Bool = false) {
        guard !testing, panel.isVisible else { return }
        if state.hasNotice {return}
        updateRanking()
        let inside=insideIsland()
        if !inside { suppressed=false }
        guard force || wasInside != inside else { return }
        wasInside=inside
        cancelHover()
        if !inside && !state.expanded {
            resize(to:compactFrame,duration:0.16)
            return
        }
        guard !suppressed, inside != state.expanded else {return}
        let speed=state.hoverSpeed
        if inside && !state.reduce {
            let peek=DispatchWorkItem { [weak self] in
                guard let self, !self.state.expanded, self.insideIsland(), !self.suppressed else {return}
                var frame=self.compactFrame.insetBy(dx:-6,dy:0)
                frame.origin.y -= 3
                frame.size.height += 3
                self.resize(to:frame,duration:speed.dwell-0.05)
            }
            hint=peek
            DispatchQueue.main.asyncAfter(deadline:.now()+0.05,execute:peek)
        }
        let job=DispatchWorkItem { [weak self] in
            guard let self, self.panel.isVisible else {return}
            guard self.insideIsland() == inside else {self.pointerMoved(force:true);return}
            if inside {self.expand()}
            else if !self.state.targeting {self.collapse()}
        }
        pending=job
        DispatchQueue.main.asyncAfter(deadline:.now()+(inside ? speed.dwell : 0.28),execute:job)
    }
}
