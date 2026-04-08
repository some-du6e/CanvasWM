# CanvasWM

CanvasWM is a minimal macOS menu-bar app that treats the visible desktop as a camera into a much larger 2D window canvas. It tracks standard app windows with the Accessibility API, stores their positions in world space, and continuously reprojects them back onto the physical displays as you pan and zoom.

## Controls

- Drag a window: left-drag a normal app window
- Pan: middle-mouse drag, hold `Space` and drag, hold `Option` and drag, or two-finger scroll
- Zoom: `Command` + scroll
- Reset view: press `R` or use the menu bar item

## Build and run

1. Open `CanvasWM.xcodeproj` in full Xcode on macOS 14+.
2. Build and run the `CanvasWM` target.
3. On first launch, macOS will prompt for Accessibility access.
4. Enable `CanvasWM` in `System Settings > Privacy & Security > Accessibility`.
5. Use the menu bar item to retry if you granted access after launch.

## AX notes

- Window enumeration uses `kAXWindowsAttribute`.
- Window movement uses `kAXPositionAttribute`.
- Window resizing for zoom uses `kAXSizeAttribute`.
- Hit-testing uses `AXUIElementCopyElementAtPosition`.

## Known limitations

- This is intentionally a proof of concept. Accessibility window movement and resizing are noticeably laggier than a compositor-based window manager.
- Some apps expose incomplete AX trees or reject size changes, so zoom may be inconsistent across apps.
- Because this version relies on global event monitors instead of a suppressing event tap, dragging inside complex app content can occasionally conflict with the app's own mouse handling.
- Multi-display coordinate conversion is handled with the union of visible screens, which is good enough for common layouts but not a perfect replacement for a true compositor.
