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

- `SlowprintCore`: models, source-payload ownership, pacing plans, capability
  adapters, and ordered configuration persistence. No UI, PDFKit, CUPS, or NIO.
- `SlowprintIPP`: IPP codec, HTTP transport, service protocol. No CUPS or UI.
- `SlowprintPDF`: PDFKit page counting and tiny child-document slicing. It
  consumes `PayloadSnapshot` values but does not own source-payload storage.
- `SlowprintCUPS`: configured-printer discovery, capabilities, submission, and
  status through the in-process Swift CUPS bridge (`CUPSBridge.swift`). Every
  libcups object is owned and released inside the bridge call that created it;
  raw pointers never escape a bridge function.
- `SlowprintEngine`: serial source-job coordination, destination completion,
  cancellation, payload cleanup, and thermal pacing. No UI or service registration.
- `SlowprintAgentControl`: `SMAppService` registration, same-user XPC contracts,
  persistent start/stop intent, and stale-queue fallback.
- `SlowprintAgentKit`: agent-owned listener, coordinator, queue registration,
  media-geometry refresh, and graceful shutdown composition.
- `SlowprintAgent`: embedded per-user LaunchAgent executable and process lifetime.
- `SlowprintApp`: SwiftUI composition root. No protocol parsing or C pointer ownership.
- `CCUPS`: system-library import of the libcups headers only. No compiled C
  sources; do not reintroduce a C target for bridge logic.

Dependencies point to exact reviewed versions. When changing a dependency, update
`Package.swift`, `Package.resolved`, notices when applicable, and tests together.
For an app release, keep the version defaults in `packaging/Info.plist`,
`scripts/package.sh`, and `justfile` synchronized with README examples and
`CHANGELOG.md`.

## Swift

- Swift 6 strict concurrency is mandatory.
- Prefer value types, `Sendable`, actors, typed IDs, `borrowing`, and scoped ownership.
- UI state and lightweight UI polling orchestration are `@MainActor`. Network
  transport, PDFKit work, CUPS calls, file I/O, and thermal pacing must never
  block the main actor. Main-actor tasks may await XPC and `Task.sleep` because
  both suspend rather than block.
- Avoid `@unchecked Sendable`. If required at a C/NIO boundary, isolate it in smallest type and document invariant.
- No force unwrap, `try!`, or silent `catch`.
- Comments explain ownership, protocol edge cases, hardware constraints, or non-obvious concurrency—not syntax.

## Changes

- `SPEC.md` owns system requirements and verification invariants.
- Add or update tests with behavior changes.
- The LaunchAgent, not the GUI, owns the listener, source jobs, print coordinator,
  and virtual queue. Closing or quitting the GUI must flush pending configuration
  writes without stopping the agent.
- Direct configuration-value controls mutate observable state synchronously.
  Operations that also require asynchronous discovery or queue refresh must expose
  their busy state. Persist complete snapshots in edit order and flush the latest
  queued write before GUI termination.
- Controlled service stop removes the owned virtual queue before unregistering the
  agent. Preserve the idempotent stale-queue fallback for an unreachable agent.
- Keep packaging scratch app bundles under the hidden `.build` tree and prohibit
  simultaneous GUI instances. Never recreate a Spotlight-visible development app.
- The outer app bundle declares `LSUIElement`; the nested agent bundle has a
  distinct identifier and declares `LSBackgroundOnly`, including after PDFKit
  initializes. Keep AppKit out of agent sources; only the GUI may promote itself
  to regular activation while a window is open. Preserve the existing printer
  UUID and shared configuration location across helper identity changes.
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

Packaging changes also require `just dmg` and `just pkg`. These local artifacts
use available signing identities automatically; without them, the app is ad-hoc
signed and the PKG may be unsigned. A distributable signed, notarized, and stapled
release requires Developer ID credentials, a notary profile, and `just release`.

The canonical icon source is `packaging/assets/slowprint-app-icon-1024.png`.
Keep it exactly 1024×1024. Packaging must generate the full ICNS, declare it
through `CFBundleIconFile`, validate the bundled resource, and preserve the
runtime Dock-icon assignment.

## Security

- Never commit signing identities, team IDs, keychain passwords, notary passwords, API keys, printer credentials, or captured documents.
- Bind advertised service intentionally and validate IPP sizes/types before allocation.
- Temporary print data uses owner-only permissions and is deleted on completion or cancellation.

## User documentation

- Keep README installation, upgrade, uninstall, first-run approval, and
  troubleshooting instructions synchronized with app and agent lifecycle changes.
- Document user-visible errors with their exact recovery path, especially
  Background Items approval and conflicting printer queues.
- Never instruct users to add the virtual printer manually; a live agent owns and
  automatically registers it.
