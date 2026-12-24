# Performance

MONO stays open all day, so it must cost almost nothing. Targets: no residual work when a module is off, under 1 % of a processor core at rest and about 1 % with the Island open.

Measured with version 0.4.0 on one Mac (MacBook Pro M1 Pro, 16 GB, macOS 26.7.5), in use at the time. Two series, 6 samples of 2 seconds each. Another Mac gives other figures.

| Situation | CPU, both series | Memory (physical footprint) |
| --- | --- | --- |
| At rest, every module but Clipboard | 0.00 and 0.07 % | 16 MB |
| Every module off | 0.05 and 0.00 % | 15 MB |
| Island open, every widget, a track playing | 3.52 and 0.72 % | 34 to 36 MB |
| Monitor's panel open | 1.82 and 1.97 % | 29 to 32 MB |

The 3.52 % holds one sample at 14.4 %, probably a pointer moving over the Island. The cost of a pointer on the Island has not been measured under control.

Opening the Island: median 29 to 30 ms, 95th percentile 32 to 35 ms, up to the first layout.

Not measured: an Intel Mac, frame rate, graphics.

## Measuring

`scripts/perf.sh` and `scripts/dev/bench.sh` measure a separate copy, never yours. `scripts/latency.sh` compares builds by alternating them.

## Lessons kept in the code

- Do not interpolate text in an animation: it fills the system's glyph cache for good.
- Do not animate SwiftUI frames on a timer for something that loops: use a Core Animation layer that exists only while visible. Two meters animated by SwiftUI were 62 to 72 % of the open Island's main-thread time.
- Do not read `volumeAvailableCapacityForImportantUsage` on the main thread: use `statfs`.
- A widget publishes each reading separately, so that a sample redraws one leaf.
