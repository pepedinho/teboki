<div align="center">
  <img src="assets/logo-slim.png" alt="Teboki" width="150" />
  <br/><br/>
  <strong>TEBOKI</strong>
  <br/>
  <sub>A small text editor built from scratch in Zig.</sub>
  <br/><br/>
  <img src="https://img.shields.io/badge/Zig-0.17.1-F5B800?logo=zig&logoColor=111111" alt="Zig 0.17.1" />
  <img src="https://img.shields.io/badge/status-early%20dev-111111?color=F5B800" alt="Early development" />
</div>

---

## Overview

**Teboki** (`boki`) is a lightweight text editor written from scratch in Zig, with no external dependencies.

Goals:
- **Simplicity first**: a small, understandable codebase.
- **Own the fundamentals**:  implement the core text model instead of relying on libraries.
- **Fast and lean**: low memory footprint, explicit allocations, direct I/O.
- **Modular**: clear separation between the text engine and the editor front-end.

## Architecture

The code is split into two modules, wired in `build.zig`:

| Path | Role |
| --- | --- |
| `src/pt_buffer/root.zig` | `pt` module: piece table text buffer |
| `src/main.zig` | Entry point (`boki` executable) |

**Why a piece table?** The original file bytes stay immutable; all edits append to an `add` buffer and the document is described as a list of pieces pointing into those two buffers. Insertions and deletions are cheap, memory is reused, and undo becomes straightforward. The module exposes `initFromByte`, `insert`, `delete`, `replace`, `writeTo`, and `len`, with bounds checks and a fuzz test comparing it against a naive buffer.

**Why Zig?** Explicit allocators and `std.Io` make memory and I/O visible, with no hidden runtime.

```bash
zig build          # build ./zig-out/bin/boki
zig build test     # run the pt_buffer tests
```

> A dedicated architecture document will be added later.

## Next steps

Updated regularly as development progresses:

- [ ] Wire the piece table into a minimal edit loop (open, edit, save)
- [ ] Terminal UI: rendering, cursor movement, scrolling
- [ ] Undo / redo and basic search
- [ ] Dedicated architecture documentation

---

Licensed under Apache-2.0.
