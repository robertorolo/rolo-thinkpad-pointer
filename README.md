# ThinkPad Pointer

An Omarchy bar widget for independent per-device pointer tuning:

- Mouse (including a Bluetooth mouse), Trackpad, and TrackPoint are separate.
- Each device gets its own Hyprland sensitivity and acceleration profile.
- Trackpads can independently enable or disable natural scrolling.
- Saved device names remain selectable while disconnected; settings take effect
  when that device reconnects.

## Installation

```bash
omarchy plugin add https://github.com/robertorolo/rolo-thinkpad-pointer.git --enable
```

This installs the plugin and enables the widget in the bar.

## Usage

Click the mouse-icon bar button, choose a device category, and use the arrows to switch
between devices in that category. Sensitivity ranges from `-1.00` to `1.00`.
Acceleration is selectable as Adaptive or Flat (1:1); Hyprland does not expose a
separate numeric acceleration-strength control.

Changes are persisted as `hl.device()` rules in a marked block in
`~/.config/hypr/input.lua`. The plugin preserves the rest of that file and
creates a timestamped backup before its first edit.
