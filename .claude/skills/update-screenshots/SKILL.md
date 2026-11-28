---
name: update-screenshots
description: Regenerate the README screenshots of the OBloodPressure app (home, chart, review and save, all readings; light and dark) from demo data in the iOS simulator, check them, and open a PR. Use when the user says "update screenshots", "refresh README screenshots", "/update-screenshots", when app UI changed (the pre-commit hook prints a reminder), or on a periodic schedule.
---

# Update README screenshots

The screenshots in `docs/screenshots/` come from the app's `-demo` mode: synthetic readings (not a real
person), no Bluetooth, in-memory storage. `scripts/update-screenshots.sh` does all of the capture.

## Steps

1. Start from an up-to-date `main` on a new branch: `git switch main && git pull && git switch -c screenshots-<date>`.
2. Run `scripts/update-screenshots.sh` (about 1 minute). Set `SIM=<name or UDID>` if there is no
   simulator with "iPhone 17 Pro" in its name. Needs Xcode, XcodeGen, ImageMagick.
   - The script builds the app, launches it with `-demo` (home) and `-demo -screen chart|review|all`,
     sets the status bar to 9:41 and the text size to Large, captures in light and dark, restores the
     simulator, and writes all files only when a screen changed visibly (more than about 1% of its pixels; `FORCE=1` writes anyway).
3. If it says `no visible change`, stop: nothing to do. Delete the branch.
4. Look at `docs/screenshots/demo-light.png` and `demo-dark.png` (Read the images). Check:
   - all 4 screens show content (no blank screen, spinner, alert or system prompt such as Bluetooth or Health access);
   - the chart has bars and the category bar; numbers do not overlap;
   - dark images are dark everywhere; no real names, device serials or real readings (demo IDs are `AA…000001`).
   If a screen is wrong, rerun once (a slow first launch can miss the 4 s wait). If it is still wrong, report it; do not commit.
5. Commit only `docs/screenshots/` ("Update README screenshots"), push, and open a PR with `gh pr create`.
   Put the light and dark collages in the PR description. Do not merge without the maintainer's approval.

## Notes

- Demo dates are relative to today, so dates and counts on the screens change from day to day. Update the
  screenshots when the UI changes, not only because the dates moved.
- To add a screen: add a case to the `-screen` argument in `ios/App/Sources/Screens.swift` and to
  `SCREENS` in the script, and update the README alt text.
- Periodic run: for example `/loop 30d /update-screenshots`, or a scheduled agent on a Mac with Xcode.
