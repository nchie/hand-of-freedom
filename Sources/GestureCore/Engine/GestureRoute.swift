/// Where a gesture that starts now goes. A drag that has pressed a button keeps its route until the
/// fingers lift. A gesture that has not pressed anything follows a change between scrolling and ignoring.
public enum GestureRoute: UInt8, Sendable, BitwiseCopyable {
    /// Turn and orbit drags and pinch zoom. The default.
    case drive = 0
    /// Leave the gesture to macOS: no drags and no zoom, and the gate lets the trackpad's own scrolling
    /// through, so the window under the pointer scrolls.
    case scroll = 1
    /// Do nothing at all: the pointer is over a game window that neither turns nor scrolls, where a press
    /// would click whatever is under it.
    case ignore = 2
}
