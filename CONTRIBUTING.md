# Contributing

Thank you for your help. Bug reports, device captures and code are all welcome.

## Before you start

- For a large change, open an issue first. Then we can agree on the approach before you write code.
- Read `docs/PLAN.md` and the specs in `protocol/`.

## Rules for code

- Clean room. Do not copy code from projects without a compatible license (for example omblepy has no license). You can use them as documentation only.
- Protocol logic goes in `ios/BPKit` (pure Swift, no CoreBluetooth) and has tests. Run `swift test` in `ios/BPKit`.
- UI: the users are often 40–80 years old. Support Dynamic Type up to the largest sizes, use 17 pt or larger text, plain words, and one primary action per screen. Check light and dark mode.
- Keep a pull request small and about one thing. Explain what changed and how you tested it. UI changes need screenshots. When a screen in the README changes, run `scripts/update-screenshots.sh` (simulator, demo data) and commit `docs/screenshots/`.
- The pre-commit hook in `.githooks/` checks slow Swift type-checking. Turn it on with `git config core.hooksPath .githooks`.

## Device captures

Captures help us support more monitors. They also contain private data.

1. Record with BP Probe (`ios/Probe`). Keep the raw log private.
2. Copy only the part that matters into a file under `protocol/captures/<model>/`.
3. Run `python3 protocol/tools/redact_captures.py <file>`. It replaces device IDs, the pairing key and readings.
4. Read the result. Make sure that it has no real readings, keys, names or serial numbers. Then open a pull request.

Never attach raw logs, screenshots with readings, or pairing keys to an issue.

## License

By contributing, you agree that your contribution is licensed under Apache-2.0 (see [LICENSE](LICENSE)).

## Code of conduct

See [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).
