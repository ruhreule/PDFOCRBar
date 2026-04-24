# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Build

The project uses **xcodegen** to generate the Xcode project from `project.yml`:

```bash
xcodegen generate          # regenerate PDFOCRBar.xcodeproj from project.yml
xcodebuild -project PDFOCRBar.xcodeproj -scheme PDFOCRBar -configuration Debug build
```

After editing `project.yml` (targets, settings, entitlements paths), always run `xcodegen generate` before opening Xcode.

There are no automated tests. Verification is manual: build → run → drag a PDF onto the menu bar icon.

## Architecture

Pure AppKit app — no SwiftUI, no scenes. Entry point is `main.swift` (avoids the `layoutSubtreeIfNeeded` recursion that the SwiftUI `Settings { EmptyView() }` scene causes).

**Data flow:**

```
Drag / NSOpenPanel
      │  URL(s)
      ▼
MenuBarController          @MainActor — owns NSStatusItem, serial pending queue
      │  URL
      ▼
OCREngine.shared           background DispatchQueue
  ├─ render(cgPage)        CGPDFPage → CGImage at 2× for Vision
  ├─ recognize(image)      VNRecognizeTextRequest (synchronous)
  └─ drawSearchablePage()  ctx.drawPDFPage + invisible CTLine overlay
      │  Data
      ▼
NSSavePanel (modal)        only sandbox-safe way to write outside the container
```

**Key design decisions:**

- **Single `CGPDFContext` for the whole output** — PDFKit's `dataRepresentation()` discards the invisible text layer when assembling pages; a single `CGContext(consumer:mediaBox:)` with `beginPDFPage`/`endPDFPage`/`closePDF` preserves it.
- **`render()` produces a CGImage used only by Vision** — the output PDF draws the original `cgPage` directly via `ctx.drawPDFPage(cgPage)`, preserving vector quality and correct orientation.
- **Vision coordinate system** — `VNRecognizedTextObservation.boundingBox` is normalized with (0,0) at bottom-left, matching the PDF coordinate origin. No transforms needed: `pdfX = obs.minX * pageWidth`, `pdfY = obs.minY * pageHeight`.
- **`DropReceivingView`** is a transparent `NSView` overlay on `NSStatusBarButton`. Mouse clicks fall through to the button (menu opens); drag events are handled by the overlay.
- **Drag IPC safety** — `draggingExited` and `performDragOperation` dispatch all callbacks via `DispatchQueue.main.async` to avoid reentrant Mach IPC (`kDragIPCCompleted` / `kDragIPCLeaveApplication`). Do **not** call `button.highlight(false)` inside `performDragOperation` — the system resets highlight state automatically after a successful drop.
- **`usesLanguageCorrection = false`** prevents Vision from loading NaturalLanguage models for every system locale (eliminates "Locale not supported" log spam). `automaticallyDetectsLanguage = true` is set on macOS 13+.

## Entitlements

Two entitlement files, selected per build configuration in `project.yml`:

| File | Config | Extra key |
|---|---|---|
| `PDFOCRBar.Debug.entitlements` | Debug | `get-task-allow = true` (required for debugger attach) |
| `PDFOCRBar.entitlements` | Release | — |

Both require `app-sandbox = true` and `user-selected.read-write = true`. The sandbox means new files can only be written via `NSSavePanel` (powerbox); direct path writes fail with "Operation not permitted".
