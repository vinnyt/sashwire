# Encode tiles in parallel (CAS-84) — design

Date: 2026-12-06. Short design, part of CAS-80. It follows tile diffing
(CAS-15). The owner's goal: Sashwire feels responsive.

## Why

When the whole window changes (scrolling, switching tabs, a resize), every
tile is encoded on one core. In a release build, a 1600 × 960 text frame of
240 tiles takes 40 ms to convert, checksum and compress. The loop can't hand
the frame off or take input until that's done. Typing, a tile or two, takes
0.3 ms.

Measured on this Mac (12 cores), with release builds at `-O`. Rows marked
"bench" come from a throwaway benchmark, not a Sashwire build: the libz rows
and the array-copy Adler-32 row.

| 1600 × 960 text frame | time | bytes |
|---|---|---|
| 240 tiles, one core (today) | 39.9 ms | ~201 KB |
| 240 tiles, `concurrentPerform` | 5.1 ms | same |
| 240 tiles, a task group | 4.8 ms | same |
| 2 tiles, one core / a task group | 0.30 / 0.21 ms | same |
| 2 / 1 tiles, before / after this change (review, M2 Max) | 0.255 / 0.141 → 0.091 / 0.085 ms | same |
| 240 / 400 tiles, before / after (review, M2 Max) | 32.3 / 55.1 → 3.2 / 5.2 ms | same |
| Adler-32 of the frame: ours / bench array copy / libz | 12.5 / 1.6 / 0.24 ms | — |
| whole frame, libz level 1 / 6 (bench) | 12 / 56 ms | 302 / 182 KB |

Adler-32 is almost a third of the time today. It reads `Data` byte by byte
through its index, and the optimizer doesn't remove that cost.

## Approaches

1. **Encode the changed tiles concurrently, and sum Adler-32 over an array
   (chosen).**
   - Tiles are independent, so each worker converts, compresses and
     base64-encodes one tile.
   - The bytes are put back in tile order, so the output is byte-for-byte
     what it is today.
   - No new dependency, and no pointer code.
   - About 8× faster for whole frames.
2. **Tune the zlib level per tile, as CAS-84 suggested** (not chosen).
   - Apple's `Compression` has no level setting, so this means linking
     libz: a C API that needs pointer code, which the design keeps to a few
     listed exceptions.
   - Level 1 is 3.4× faster than Apple's but 50% bigger. On Wi-Fi, bytes
     cost more time than they save: 100 KB more is about 16 ms at 50 Mbit/s.
3. **Move encoding off the loop into `FrameOutput`** (not chosen).
   - With approach 1 the worst case is about 5 ms.
   - Moving it would separate "the last frame sent" from the frame actually
     encoded, and a failed encode would then leave that record stale.

## Design

- **`FrameDrawing.update`** stays synchronous, so its callers and their
  tests don't change.
  - It encodes the tiles with `DispatchQueue.concurrentPerform`. Each
    iteration makes one tile's bytes: the cursor move plus
    `transmitAndPlace` of its image.
  - Each tile's bytes go into its slot in a `Mutex`-guarded array. The
    output is assembled in tile order.
  - If any tile fails, the result is nil, as today.
- **Why `concurrentPerform` rather than a task group:**
  - The two measure the same.
  - The work is CPU-bound and already synchronous on the loop.
  - A task group would make `FrameDrawing` async, changing about 40 test
    call sites, some of them in synchronous helpers.
- **`Zlib.adler32`** copies its bytes into a `[UInt8]` and sums by index.
  - It is 8× faster, with the same results.
  - Wrapping additions are safe there: the 5,552-byte blocks already keep
    the sums below 2^32.

## Steps (test-first)

1. **Pin the output.**
   - Add a `FrameDrawingTests` case: a frame whose tiles all differ, drawn
     whole and as a changed subset, equals the tiles drawn one by one, in
     tile order.
   - Add a `ZlibTests` case: Adler-32 of a long varied input matches a
     reference value from Python's `zlib.adler32`.
   - Both pass on today's code. This is a speed refactor, so the tests pin
     behaviour rather than fail first.
2. **Adler-32 over an array.** The suite stays green.
3. **Concurrent tile encoding.** The suite stays green, and the coverage
   gate passes.

## Done when

- The suite and the coverage gate pass.
- On the owner's Mac, the timing log's encode max while scrolling is under
  half of 0.3.1's.
