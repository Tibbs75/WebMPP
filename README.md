# WebMPP — View and edit Microsoft Project files in your browser

A **zero-installation** web app for **Windows, Mac, Linux, Chromebook, and iPad** that opens and saves native Microsoft Project **`.mpp`** (Project 2010–2024+) and Project **`.xml`** (MSPDI) files directly in your browser.

- **No installation, no `.exe`, no Windows SmartScreen, no macOS Gatekeeper, no Microsoft Project licence required.**
- **100% private & local**: Binary `.mpp` reading and writing runs inside a WebAssembly worker (`xml2mpp.wasm`, compiled from our Swift `MPPWriter` engine) directly in your browser tab. **Your schedules are never uploaded to any server.**
- **Works offline (PWA)**: Once opened, WebMPP caches itself locally in your browser and can optionally be pinned/installed from Chrome or Edge's address bar.

## Live App (GitHub Pages)
Open: **https://tibbs75.github.io/WebMPP/**

## Features
- **Direct native `.mpp` open & save (`Ctrl+S` / `⌘S`)**: Preserves original `.mpp` templates, views, tables, cell/bar colours, Timeline, completion `%`, and outline collapse.
- **Save `▾` menu**:
  - **Save as `.mpp`** (`Ctrl+S` / `⌘S`)
  - **Save as Project XML…** (`Ctrl+Shift+S` / `⇧⌘S`)
  - **Export as PDF…** (`Ctrl+P` / `⌘P` — choose Full Gantt or Timeline-only, then Save as PDF in Landscape)
  - **Export Cells as CSV…**
  - **Project Title…**
- Interactive Task Grid (with Format Painter `Ctrl+Alt+C` / `Ctrl+Alt+V`), Gantt Chart (split tasks, critical path, progress lines, calendars), and multi-bar Timeline view with PNG export.

## Local Development & Testing
```bash
# Swift MPPWriter unit tests (16 tests)
swift test --package-path MPPWriter

# Headless Chrome E2E tests (uses Python stdlib HTTP server — zero dependencies)
python3 tests/run_tests.py
```
