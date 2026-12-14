# Pomodoro (`sphyr/pomodoro` for Noctalia)

Timed & Freedom study timer plugin for **Noctalia** (`plugin_api = 60`) with a full-screen break overlay (`layer.luau`), automatic DND, weekly streak & earned freeze tracking, 16-week study heatmap, and a tagged Taskpad with 30-day SVG tag analytics.

## Features

- **Timed & Freedom Modes:** Configurable focus (`1–720m`), short break (`1–180m`), long break (`1–240m`), and long-break cadence (`0–12`), or indefinite Freedom study/break sessions.
- **Full-Screen Break Overlay:** Interactive overlay (`break-screen`) with skip/extend/resume controls.
- **Stats & Taskpad:** Rolling study history with 16-week heatmap, weekly streaks, freeze tiers, task tags, and a 30-day SVG tag pie chart (`tag-pie.svg`).
- **In-Panel Bar Reorder:** `◀` / `▶` header buttons move `sphyr/pomodoro:widget` across `start`/`center`/`end` bar lanes via `move-bar-widget.py`.

## Installation

1. Copy (or symlink) the plugin into Noctalia's local plugins directory:
   ```bash
   mkdir -p ~/.config/noctalia/local-plugins ~/.config/noctalia/scripts
   cp -r . ~/.config/noctalia/local-plugins/pomodoro
   cp scripts/move-bar-widget.py ~/.config/noctalia/scripts/
   ```
2. Add the local plugin source and widget to `~/.config/noctalia/config.toml` (and enable `sphyr/pomodoro` in Noctalia settings):
   ```toml
   [bar.default]
   center = [ "sphyr/pomodoro:widget", "clock", "cpu", "ram" ]

   [plugins]
   enabled = [ "sphyr/pomodoro" ]

       [[plugins.source]]
       enabled = true
       kind = "path"
       location = "/home/<user>/.config/noctalia/local-plugins"
       name = "local"
   ```
3. Reload Noctalia or enable `sphyr/pomodoro` via `noctalia msg plugins enable sphyr/pomodoro`.

## Bar Interactions

- **Left-click:** Open/close panel
- **Right-click:** Start/pause timer or continue ready phase
- **Middle-click:** Skip current phase
- **Vertical scroll:** Adjust remaining time by ±1m (timed mode)

## License

MIT — see [LICENSE](LICENSE).
