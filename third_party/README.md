# Third-party code with corrections

Copies of published packages that need a correction before their authors have released one. Never edit a copy by hand: change the patch and run `python3 tool/vendor.py --write`.

| Package | Why |
|---|---|
| `matrix` 20.0.0, AGPL-3.0-or-later, © Famedly GmbH | Three read functions of the database cache could replace newer values with older ones, so a message was missing after some restarts. Reported as [#2641](https://github.com/famedly/matrix-dart-sdk/issues/2641). A transaction inside of another one tore that apart, with the same result, one that failed swallowed later writes, and one that began beside another write could lose either of them; not reported yet. An own message kept a wrong place among those that came while it was sent, until the chat was opened again, and one that was deleted, or dropped by a gap in the sync, before the answer to it came was shown again; not reported yet. A false key from the backup or from another device could replace a known message key, or keep out the real one that came later; not reported yet |

`python3 tool/vendor.py` downloads the published archive, checks its SHA-256, applies the patch and compares every file with the copy here. CI runs it, so nothing else can be changed unnoticed. It also asks OSV for known vulnerabilities, because scanners skip local copies.

**When a correction is released upstream:** remove the copy and the patch, and depend on the published version. `packages/app_matrix/test/sdk_cache_test.dart` stays and shows whether it works.
