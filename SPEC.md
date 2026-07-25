# slowprint System Specification

## §G Goals

1. Provide macOS 26 Tahoe virtual IPP printer named `slowprint`.
2. Accept PDF print job once. Slice one destination job per physical sheet. Never resend full source PDF.
3. Pace destination jobs with user delay. Keep UI responsive.
4. Route to any configured macOS printer except slowprint instances.
5. Expose duplex, input tray, media type, and quality. Allow printer adapters to add settings.
6. Install per user without admin when possible. Produce signed, notarized DMG and PKG.
7. Use Swift 6.3 stable, strict concurrency, typed models, SwiftUI, PDFKit, CUPS, and nonblocking network I/O.
8. Register the slowprint queue automatically so it appears in standard macOS print dialogs without a manual System Settings step.

## §C Constraints

1. Target macOS 26 only. No compatibility code for older macOS or Swift.
2. Runtime must not invoke `lp`, `lpr`, `lpstat`, `osascript`, shell, or Python.
3. Runtime dependencies limited to Apple/system frameworks and exact SwiftNIO 2.101.3.
4. Source PDF remains in memory through configurable limit, then spills to owned temporary file. Each child PDF contains only next sheet pages.
5. Automatic duplex hardware cannot pause between front and back. `impression` pacing charges one delay unit per side after sheet exits; `sheet` pacing charges one unit per sheet.
6. Slowprint server accepts PDF only. Unsupported document formats receive IPP client error.
7. Queue executes serially to preserve page order and thermal delay.
8. Signing credentials come only from keychain or environment. Repository contains no identity, team ID, password, or API key.
9. Long work runs outside `MainActor`. UI updates run on `MainActor`.
10. Repository changes preserve Apache-2.0 licensing and SwiftPM reproducibility.
11. Runtime queue registration uses in-process CUPS administration APIs and may request macOS printer-administration authorization. Runtime never spawns `lpadmin`; package installation may register the same permanent queue while already elevated.

## §I Invariants

1. Destination catalog excludes queue/service whose stable ID, name, URI, or make/model identifies slowprint.
2. Simplex plan contains one source page per child. Duplex plan contains two consecutive source pages per child except final odd page.
3. Every child is submitted once, reaches terminal destination state, then next child may start.
4. Delay occurs only between children, never after final child. Sheet delay = configured delay. Impression delay = configured delay multiplied by child page count.
5. Cancellation stops future child submission, cancels active destination job when possible, and deletes owned temporary payload.
6. IPP response preserves request ID and emits operation attributes before job/printer attributes.
7. Configuration rejects unavailable destination or unsupported selected capability before source job enters printing state.
8. Printer setting adapter selection is deterministic: highest priority matching adapter wins; generic adapter always exists.
9. CUPS bridge owns and frees every copied destination, capability, option, HTTP connection, and job array.
10. App can start, stop, and restart listener without blocking main thread or leaving bound port/service registration.
11. Persisted config decodes defensively. Invalid or obsolete choices fall back to supported defaults.
12. Release pipeline verifies signature, submits notarization, staples ticket, and assesses artifact before success.
13. Every app bundle declares and contains the slowprint ICNS resource, and the running app installs that image as its application icon for Dock and window identity.
14. Pause duration uses one native numeric Stepper labeled `Seconds`, aligned as a standard Form row, constrained to 0–3,600 seconds, with no duplicate visible unit label.
15. The IPP listener uses fixed loopback address `127.0.0.1:8631`. Registration creates or repairs one permanent, unshared `slowprint` queue using the bundled driverless queue descriptor. An unrelated conflicting queue produces an actionable error and is never overwritten.
16. Standard Core Printing must instantiate the registered queue, and Preview’s printer popup must expose it as `slowprint`. A temporary/discovered CUPS destination or `lpstat` visibility alone does not satisfy registration.

## §V Verification

1. Unit test destination filtering with name, URI, model, and stable-ID variants.
2. Unit test simplex, even duplex, odd duplex, sheet delay, impression delay, zero delay, and no trailing delay.
3. Unit test coordinator ordering, completion wait, failure stop, cancellation, and mock sleeper timing.
4. Unit test IPP encode/decode round trips, repeated values, request-ID preservation, truncated input, bad tags, and PDF validation.
5. Unit test memory payload and spill payload cleanup.
6. PDFKit tests assert child page counts and source order for simplex and duplex.
7. Capability tests cover generic AirPrint mapping, HP aliases, quality enum labels, adapter priority, defaults, and unknown vendor values.
8. Persistence tests cover round trip, corrupt JSON, missing destination, and obsolete setting.
9. Integration test starts listener on loopback, sends Get-Printer-Attributes and Print-Job, and observes accepted job.
10. `swift test`, release build, strict-concurrency compile, app bundle validation, and shell lint pass.
11. Packaging dry run produces app, DMG, and PKG without secrets. Signed release path requires environment identities and notary profile.
12. Notarize mode without an Installer identity removes any same-version PKG before release work and leaves no PKG at that path; with an Installer identity it produces the signed, stapled PKG.
13. Packaging test converts the checked-in 1024×1024 icon master into a multi-resolution ICNS, installs it in a temporary app bundle, and validates the declared icon resource.
14. Source regression test requires the formatted, bounded native Stepper and rejects the nested titled TextField or a separate lowercase `seconds` label.
15. Mocked tests cover first registration, duplicate registration, retry after failure, and changed registration. An installed-app test verifies one permanent queue remains usable across an app restart on the fixed port.
16. `TestV16_CorePrintingQueue` rejects `CUPS-Create-Local-Printer`, requires permanent `CUPS-Add-Modify-Printer` registration with the bundled descriptor, and live release verification requires non-nil `NSPrinter(name: "slowprint")` plus a `slowprint` item in Preview’s printer popup.

## §T Tasks

| ID | Status | Goal |
|---|---|---|
| T1 | x | Create SwiftPM scaffold, system bridge, policy docs, license, and repo tooling. |
| T2 | x | Implement typed core models, settings adapters, scheduling, payload ownership, and persistence. |
| T3 | x | Implement IPP codec, HTTP server, and job registry. |
| T4 | x | Implement PDFKit slicing, CUPS discovery/submission, and paced coordinator. |
| T5 | x | Implement SwiftUI configuration, job monitoring, lifecycle, and destination controls. |
| T6 | x | Implement mocks and full unit/integration test suite. |
| T7 | x | Implement bootstrap, user install, app/DMG/PKG build, signing, notarization, and release checks. |
| T8 | x | Verify clean build/tests/artifacts and finish user/contributor documentation. |
| T9 | x | Implement automatic queue-registration foundations and stable listener addressing. (§I15, §V15) |
| T10 | x | Replace temporary discovery with permanent Core Printing registration. (§I15, §I16, §V16) |

## §B Bugs

| ID | Date | Root cause | Recurrence guard |
|---|---|---|---|
| B1 | 2026-07-24 | Optional-PKG notarization skipped creation but did not remove a stale unsigned same-version PKG from `dist`. | V12 |
| B2 | 2026-07-24 | The bundle declared no app icon and packaging copied no icon resource, so macOS used its generic executable icon. | V13 |
| B3 | 2026-07-24 | A titled TextField nested inside LabeledContent rendered a second label in the value column, wrapping `Seconds` and duplicating a separate unit string. | V14 |
| B4 | 2026-07-24 | Bonjour advertisement alone did not create a configured macOS print destination, so Preview had no guaranteed `slowprint` queue to enumerate. | V15 |
| B5 | 2026-07-24 | `CUPS-Create-Local-Printer` produced a discovered temporary destination that Preview filtered and CUPS later garbage-collected; verification checked only `lpstat`, not Core Printing. | V16 |
