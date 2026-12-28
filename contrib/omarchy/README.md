# Omarchy bar control for head tracking

A bar icon for [Omarchy](https://omarchy.org) that starts and stops MousePods in head-tracking-only mode and
shows battery, live head position, recenter, calibration and tuning. Left-click opens it, right-click recenters.

These steps assume the repository is in `~/mousepods` with its Python environment in `.venv`; otherwise edit the
paths in `mousepods.service`. Run them from the repository folder:

```bash
mkdir -p ~/.config/systemd/user ~/.config/omarchy/plugins
cp contrib/omarchy/mousepods.service ~/.config/systemd/user/
systemctl --user daemon-reload
cp -r contrib/omarchy/gmunster33.head-tracking ~/.config/omarchy/plugins/
omarchy bar put gmunster33.head-tracking --section right
```

Optional recenter key (numpad `.`), in `~/.config/hypr/bindings.lua`:

```lua
local mp = os.getenv("HOME") .. "/mousepods/"
o.bind("code:91", "Recenter head tracking", mp .. ".venv/bin/python " .. mp .. "airpods_mouse_controller.py --send recenter",
  { ignore_mods = true, non_consuming = true })
```

Optional joystick or throttle button, in `config.json` (vendor and product in hex, evdev key code; restart MousePods
after changing it):

```json
"recenter_button": {"vendor": "0738", "product": "a221", "code": 719}
```

**War Thunder (native Linux):** bind *View in battle* X and Y to "MousePods head tracker" and set **Relative control**
to **No** on both axes. With it on, the camera keeps turning while your head is off centre.
