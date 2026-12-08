# ADR 0007: macOS per-app default CN/EN + per-window mode memory

- **Status:** Accepted
- **Date:** 2026-12-08

## Context

The macOS adapter used one process-wide Chinese/English bit, so switching between a terminal (wants English) and a chat app (wants Chinese) required manual toggling every time. Users want (a) certain apps to always start in a fixed mode when entered from another app, and (b) every other situation to restore whatever mode was last used in that app/window.

## Decision

1. **Context key:** `bundleIdentifier()` of the IMK client plus the frontmost layer-0 on-screen `CGWindowNumber` owned by that app's pid, resolved in `activateServer`. Window titles are not read, so no Screen Recording permission is needed. If no window is found the key falls back to app-level.
2. **Resolution policy** (`InputModeMemory`, pure Foundation, unit-tested):
   - Different app than the previous activation and a rule exists → rule default.
   - Different app, no rule → remembered window mode → remembered app mode → keep current.
   - Same app, other window → remembered window mode → keep current (rules do not re-apply inside an app).
   - Same window → unchanged.
   - Manual toggles and resolved activations are recorded for the current window and app.
3. **Persistence:** rules live in `settings.json` as optional `appInputModeRules: [{bundleIdentifier, mode}]` (ADR 0004 layout). Remembered modes are in-memory only, capped at 512 windows.
4. **Editing:** Settings window rules table (Add App… / mode popup / Remove) and an IME-menu submenu for the current app.
5. **Own bundle excluded:** activations from the IME's own Settings window are ignored.

## Consequences

- The live mode bit stays process-wide (hotkey/debounce behavior unchanged); it is just rewritten on activation.
- Window identity depends on `CGWindowList` ordering at activation time; apps whose text clients activate before the window reorders may be attributed to the previous window of the same app.
- Remembered modes reset on IME restart; only rules survive.

## Alternatives considered

| Alternative | Why not |
| --- | --- |
| Key by `IMKInputController` instance | Controller lifetime/sharing differs per host app; not a stable window identity |
| Accessibility API focused window | Requires Accessibility permission prompt for an IME |
| Persist remembered modes to disk | Window numbers are not stable across launches |

## References

- [../platforms/macos/index.md](../platforms/macos/index.md)
- [0004-macos-settings-xdg-config.md](0004-macos-settings-xdg-config.md)
