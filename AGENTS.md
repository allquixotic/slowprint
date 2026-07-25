# AGENTS.md

## Scope

Rules apply to whole repository.

## Product boundaries

- Target current declared Swift stable release and macOS Tahoe only. Do not add fallback code for older platforms.
- Keep runtime work in process. Never invoke `lp`, `lpr`, `lpstat`, `osascript`, shell, or Python from app.
- Preserve driverless IPP document transport. Do not add a custom CUPS backend,
  executable filter, vendor driver, kernel extension, or privileged daemon. The
  queue-description PPD is permitted only to make the permanent IPP queue
  visible to Core Printing; it must derive media geometry from the selected
  destination, route PDF unchanged, and pass `cupstestppd`.
- Never advertise document format unless decoder and tests support it.
- Never treat job submission as physical completion. Wait for terminal destination state before pacing next child.
- Keep automatic-duplex limitation explicit: printer controls interval between sides. Impression pacing multiplies post-sheet delay.
- Connect configured destinations through CUPS scheduler, not directly to device. Direct device mode excludes USB, shared, and driver-backed queues.

## Architecture

- `SlowprintCore`: models, scheduling, capability adapters, persistence contracts. No UI, PDFKit, CUPS, or NIO.
- `SlowprintIPP`: IPP codec, HTTP transport, service protocol. No CUPS or UI.
- `SlowprintPDF`: PDFKit slicing and source payload access.
- `SlowprintCUPS`: configured-printer discovery, capabilities, submission, and status through in-process CUPS bridge.
- `SlowprintApp`: SwiftUI composition root. No protocol parsing or C pointer ownership.
- `CCUPSBridge`: smallest safe C surface over system CUPS. Every copied object needs paired free path.

Dependencies point to exact reviewed versions. Update version, `Package.resolved`, release notes, and tests together.

## Swift

- Swift 6 strict concurrency is mandatory.
- Prefer value types, `Sendable`, actors, typed IDs, `borrowing`, and scoped ownership.
- UI state is `@MainActor`. Network, PDF, CUPS, polling, and sleep never run on main actor.
- Avoid `@unchecked Sendable`. If required at a C/NIO boundary, isolate it in smallest type and document invariant.
- No force unwrap, `try!`, or silent `catch`.
- Comments explain ownership, protocol edge cases, hardware constraints, or non-obvious concurrency—not syntax.

## Changes

- `SPEC.md` owns system requirements and verification invariants.
- Add or update tests with behavior changes.
- Printer-specific support belongs in adapter conforming to `PrinterSettingAdapter`; generic behavior must remain usable.
- Unknown vendor settings pass through as raw IPP/CUPS strings. Do not guess semantic mappings.
- Every advertised paper dimension and imageable area comes from the selected destination. Never add fixed virtual-printer margins or claim borderless geometry not reported by CUPS.
- Preserve source jobs until all child jobs terminate or cancel; always clean owned spill files.

## Verification

Run before handoff:

```sh
just check
just test
just bundle
```

Packaging changes also require unsigned `just dmg` and `just pkg`. Signed release requires local Developer ID credentials and `just release`.

The canonical icon source is `packaging/assets/slowprint-app-icon-1024.png`.
Keep it exactly 1024×1024. Packaging must generate the full ICNS, declare it
through `CFBundleIconFile`, validate the bundled resource, and preserve the
runtime Dock-icon assignment.

## Security

- Never commit signing identities, team IDs, keychain passwords, notary passwords, API keys, printer credentials, or captured documents.
- Bind advertised service intentionally and validate IPP sizes/types before allocation.
- Temporary print data uses owner-only permissions and is deleted on completion or cancellation.
