# Spotlight apps

`build_apps.sh` generates two AppleScript apps in `~/Applications` so you can
trigger the blocker from Spotlight:

- **Focus On** → runs `focus on`
- **Focus Off** → runs `focus off` (opens Terminal for the reflection challenge)

```bash
./apps/build_apps.sh            # installs into ~/Applications
./apps/build_apps.sh /Applications   # or somewhere else
```

Each app opens Terminal and runs the matching `focus` command. Terminal is
required because `focus off` shows the type-it-out reflection challenge and may
prompt for your sudo password. After building, type "Focus On" or "Focus Off"
into Spotlight (⌘-Space) to run them.

> With the launchd daemon installed (`focus install`), you usually don't need
> these at all — the schedule blocks during work hours automatically. The apps
> are handy for an ad-hoc `focus on` or a temporary `focus off`.
