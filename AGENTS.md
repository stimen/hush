# Project Rules — Hush (macOS)

## UI, Layout & Motion

- **Mandatory:** Before making any changes to UI, layout, controls, or animations, read and follow [MOTION.md](./MOTION.md).
- Keep the **Swiss Editorial / utilitarian audio instrument** aesthetic strictly intact: `0px` corner radius, crisp `1px` dividers, paper canvas, high contrast, monospace typography.
- **Forbidden:** standard Apple HIG styling, macOS Liquid Glass, vibrancy/blur materials, rounded corners, drop shadows, system capsules, bounce springs (`bounce > 0`), and `scaleEffect` on `1px`-bordered buttons or album artwork.
- Respect `@Environment(\.accessibilityReduceMotion)` (instant `nil` state switches), explicit `value:` on every `.animation(...)`, fine-grained `@Observable` reads in leaf views, proper `accessibilityLabel`s, and RU-layout ANSI keyCode fallbacks for macOS shortcuts.

## Skills Map (`~/.gemini/config/skills`)

- **Allowed & used** (`MOTION.md` always takes precedence; adapt any web/touch examples to macOS SwiftUI):
  - `write-swift`, `swiftui-animation`, `fix-layout-shift`, `gestures`, `choreograph`, `emil-design-eng`, `improve-animations`, `break-ui`, `learn-taste`
- **Ignore in this repository:**
  - `apple-design`, `mobile-native`, `animate-expo`, `frontend-design`, `stitch`, `ask-sonner`, `pick-ui-library`
