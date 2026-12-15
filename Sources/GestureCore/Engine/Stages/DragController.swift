struct DragMembers: BitwiseCopyable {
    var count: Int32
    var ids: InlineArray<4, Int32>

    func contains(_ id: Int32) -> Bool {
        for k in 0..<Int(count) where ids[k] == id { return true }
        return false
    }
}

/// The drag state machine.
///
///     idle ──counted maps to a button──► armed ──travel ≥ dragStartMM──► dragging
///                                          (frames where a finger is lifting off add no travel;
///                                           a landing finger that would change the button holds the press)
///      ▲                                  │ count changes: re-arm, travel 0     │
///      └──────── count 0 or unmapped ─────┘                                     │
///      ▲                                                                        │
///      ├─ member dropout too long, or palm ◄────────────────────────────────────┤
///      └─ member lifts, target inactive, abort: the fingers still down are spent ◄──┘
///
///   idle or armed ──route is scroll or ignore──► scrolling or ignoring ──no counted finger──► idle
///      (nothing is pressed or moved; while scrolling the gate lets the trackpad's own scrolling through.
///       until a button is down, scroll and ignore follow the route, so a late marker reading still applies)
///
/// The button is latched at press and the member set is frozen, so a grazing extra finger can never
/// switch buttons. A member lift ends the whole gesture for every finger then on the pad: they are marked
/// spent in the tracker and no longer count, so the end of a turn or orbit never turns into an accidental
/// click. That memory belongs to those fingers, not to the pad: a resting palm or thumb does not hold it,
/// and fingers that land afterwards start a new gesture at once. While a spent finger is still down and
/// nothing else is going on, the engine reports `suspended`.
struct DragController: BitwiseCopyable {
    enum Phase: BitwiseCopyable {
        case idle
        case armed(count: Int32, travelMM: Float)
        case dragging(MouseButton, DragMembers)
        /// Left to macOS (`passScroll`) or ignored.
        case passive(passScroll: Bool)
    }

    var phase: Phase = .idle

    var members: DragMembers? {
        if case .dragging(_, let m) = phase { return m }
        return nil
    }

    /// `leftovers`: a spent finger is still on the pad.
    func publicPhase(leftovers: Bool) -> EngineState.Phase {
        switch phase {
        case .idle: leftovers ? .suspended : .idle
        case .armed(let count, _): .armed(count: count)
        case .dragging(let button, let m): .dragging(button, members: m.count)
        case .passive(let passScroll): passScroll ? .scrolling : .ignoring
        }
    }

    var isPassive: Bool {
        if case .passive = phase { return true }
        return false
    }

    var armedTravelMM: Float {
        if case .armed(_, let travel) = phase { return travel }
        return 0
    }

    mutating func step(count: FingerCount, motion: GroupMotion, tracker: inout ContactTracker, cfg: EngineConfig,
                       targetActive: Bool, route: GestureRoute, mapper: inout MotionMapper, out: inout EngineOutput) {
        switch phase {
        case .passive(let passScroll):
            if !targetActive || count.counted == 0 {
                phase = .idle
            } else if route == .scroll || route == .ignore {
                let pass = route == .scroll
                if pass != passScroll { phase = .passive(passScroll: pass) }
            }

        case .idle:
            if targetActive, route != .drive, count.counted > 0 {
                phase = .passive(passScroll: route == .scroll)
            } else if targetActive, cfg.mapping.button(for: count.counted) != nil {
                phase = .armed(count: count.counted, travelMM: 0)
            }

        case .armed(let armedCount, let travel):
            guard targetActive, let button = cfg.mapping.button(for: count.counted) else {
                phase = .idle
                return
            }
            // Nothing is pressed yet, so the gesture can still go elsewhere.
            if route != .drive {
                phase = .passive(passScroll: route == .scroll)
                return
            }
            if count.counted != armedCount {
                phase = .armed(count: count.counted, travelMM: 0)
                return
            }
            // A finger rolling off the pad shrinks and its centre slides; that drift is not a swipe.
            guard !motion.liftingOff else { return }
            let total = travel + length(motion.meanDeltaMM)
            guard total >= cfg.thresholds.dragStartMM else {
                phase = .armed(count: armedCount, travelMM: total)
                return
            }
            // A finger about to land would change the button: wait for it instead of pressing the wrong one.
            if count.approaching > 0, cfg.mapping.button(for: armedCount + count.approaching) != button {
                phase = .armed(count: armedCount, travelMM: total)
                return
            }
            out.press = button
            out.held = button
            phase = .dragging(button, DragMembers(count: min(armedCount, 4), ids: count.ids))
            mapper.reset()
            out.movePx = mapper.map(deltaMM: motion.meanDeltaMM, cfg: cfg.pointer)

        case .dragging(let button, _):
            if !targetActive || !count.membersAlive {
                out.release = button
                // A dropout or a palm is the sensor's doing, not the hand's: the fingers may carry on.
                if !targetActive || count.memberLifted { tracker.retireFingers() }
                phase = .idle
                mapper.reset()
            } else {
                out.held = button
                out.movePx = mapper.map(deltaMM: motion.meanDeltaMM, cfg: cfg.pointer)
            }
        }
    }

    /// Releases a held button and ends whatever was going on. The caller retires the fingers still down.
    mutating func abort(out: inout EngineOutput) {
        if case .dragging(let button, _) = phase { out.release = button }
        phase = .idle
    }
}
