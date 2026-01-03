# Nim Tobari Porting Notes

## Sources and References

- Go Tobari repository: https://github.com/goccy/tobari
- Tobari design article (Japanese): https://goccy54.hatenablog.com/entry/2025/12/29/224557
- Tobari README (raw): https://raw.githubusercontent.com/goccy/tobari/master/README.md

## Design Philosophy

Tobari targets **AI-era testing**: reduce redundant tests by showing which test or scenario caused coverage, and which code should have been reached by that scenario. The Nim port keeps the same core ideas:

- **Scoped coverage**: map coverage to a named scope (scenario/test/context).
- **Reachable set**: compute the "should reach" set from actual execution and a static call graph.
- **Concurrency-friendly**: keep multiple scopes active under concurrent requests.

## Nim Porting Changes

- **Instrumentation**: Nim uses compile-time macros (`{.tobari.}`) instead of Go's `-cover -overlay -toolexec` tooling.
- **Concurrency model**: Nim does not expose Goroutine IDs. Scopes are propagated via a thread-local stack and explicit context APIs (`captureScope`, `runWithContext`, `runWithContextAsync`).
- **Granularity**: procedure-level coverage is always available; statement/branch coverage is optional (`-d:tobariLine`, `-d:tobariBranch`).
- **Metadata output**: compile-time metadata emission is done via `-d:tobariEmitPath=...` rather than `GOCOVERDIR` or `go tool cover` outputs.

## Feature Matrix

| Capability | Go Tobari | Nim Tobari | Notes |
| --- | --- | --- | --- |
| Scoped coverage by name | Yes | Yes | `coverWithName` in both |
| Test-only scopes | Yes | Yes | Use test name as scope name |
| Concurrency isolation | Yes | Yes | Nim uses scope stack + context APIs |
| Goroutine ancestry filtering | Yes | Partial | Nim lacks GID/parent GID; use explicit context propagation |
| Static call graph for "should" | Yes | Yes | Nim uses AST call collection |
| Line/branch coverage | No | Yes (optional) | Enabled via `-d:tobariLine` / `-d:tobariBranch` |
| E2E server usage | Yes | Yes | Use HTTP/gRPC middleware in Nim for scope selection |
| CLI flag helper | Yes | Yes | `tobari flags` prints Nim compile flags |

## Recommended Usage Patterns

- **Distributed systems**: propagate scope names across services (headers/metadata) and call `coverWithName` at request entry.
- **ML workflows**: scope by dataset split, experiment ID, or pipeline stage to reduce redundant tests.
- **Library code**: scope by test name or scenario in unit/contract tests for AI test generation.

## Reporting and Cost Controls

- Reports: `tobari report` can emit `summary`, `html`, and `lcov` for CI ingestion.
- Cost controls: `setPointSampleRate`, `setPointBudget`, `setPointKinds`, and `setAdaptiveSampling` trade precision for performance in large deployments.

## Known Limitations

- Static call graph can over-approximate dependencies for dynamic dispatch.
- Coverage points are limited to `{.tobari.}` procedures.
- Statement/branch points are coarse-grained and do not map to all Nim syntactic sugar.
- Coverage state is thread-local; multi-thread aggregation is a future enhancement.
