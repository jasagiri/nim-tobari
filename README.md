# Nim Tobari (Scoped Coverage)

This repository is a Nim-focused port of the Tobari design: scoped coverage that tells not only **where** code executed, but **what** execution context caused it. The goal is AI-era test generation: each test can be mapped to its unique coverage footprint and the set of functions it *should* reach.

## Design Summary

- **Scoped coverage**: `coverWithName("ScenarioA", ...)` isolates counters per scope name, even under concurrent requests.
- **Context propagation**: a thread-local scope stack tracks the active scope; `captureScope` / `runWithContext` let you propagate scope to threads or async tasks.
- **"Should reach" calculation**: a compile-time call graph is recorded from instrumented procedures. Runtime coverage computes reachable procedures from those actually executed.

## Install (CLI)

Build the CLI with Nim:

```console
scripts/build.sh
```

Get compile flags:

```console
bin/tobari flags --emit=tobari/tobari.json --line --branch
```

## Usage (Library)

Instrument procedures with `{.tobari.}` and register metadata in the root module.

```nim
import tobari

proc hello() {.tobari.} =
  echo "hello"

proc runScenario() {.tobari.} =
  hello()

when isMainModule:
  initTobari()
  coverWithName("ScenarioA", proc() {.gcsafe.} = runScenario())
  writeCoverageJson("tobari.cover.json")
```

Compile with instrumentation:

```console
nim c -d:tobari -d:tobariEmitPath=tobari/tobari.json -d:tobariLine -d:tobariBranch src/main.nim
```

## Example

Run the basic example:

```console
nim c --nimcache:./build/.nimcache --path:./src -o:build/bin/basic -d:tobari -d:tobariLine -d:tobariBranch -d:tobariEmitPath=build/tobari/tobari.json examples/basic/main.nim
./examples/basic/main
```

The report is written to `tobari/tobari.cover.json`.

Run the HTTP scoped example (distributed usage):

```console
nim c --nimcache:./build/.nimcache --path:./src -o:build/bin/http -d:tobari -d:tobariLine -d:tobariBranch -d:tobariAsync -d:tobariEmitPath=build/tobari/tobari.json examples/http/main.nim
./examples/http/main
```

Then, in another terminal:

```console
curl -H 'X-TOBARI-SCOPE: ScenarioA' http://127.0.0.1:8080/foo
curl -H 'X-TOBARI-SCOPE: ScenarioB' http://127.0.0.1:8080/bar
curl http://127.0.0.1:8080/coverend
```

Run the async messaging example:

```console
nim c --nimcache:./build/.nimcache --path:./src -o:build/bin/messaging -d:tobari -d:tobariLine -d:tobariBranch -d:tobariAsync -d:tobariEmitPath=build/tobari/tobari.json examples/messaging/main.nim
./examples/messaging/main
```

Run the gRPC example (requires a Nim gRPC library; adjust imports to your stack):

```console
nim c --nimcache:./build/.nimcache --path:./src -o:build/bin/grpc -d:tobari -d:tobariLine -d:tobariBranch -d:tobariAsync -d:tobariGrpcExample examples/grpc/main.nim
```

## Porting Notes

See `docs/porting-notes.md` for design sources, porting changes, and a feature matrix.

## Reporting and CI

Generate reports with the CLI:

```console
bin/tobari report --in=build/tobari/tobari.cover.json --format=summary
bin/tobari report --in=build/tobari/tobari.cover.json --format=html --out=build/coverage.html --sources=src,examples
bin/tobari report --in=build/tobari/tobari.cover.json --format=lcov --out=build/coverage.lcov
```

More details are in `docs/reporting.md`.

## Cost Controls

For large codebases or ML pipelines, use runtime controls to reduce overhead:

- `setPointSampleRate(rate)` records 1 out of N points deterministically.
- `setPointBudget(maxPoints)` caps total recorded points per scope.
- `setPointKinds(stmtPoints, branchPoints)` disables fine-grained points at runtime.
- `setAdaptiveSampling(maxPoints, maxRate)` increases sampling when points exceed `maxPoints`.

These controls trade precision for speed and memory.

## Output

`writeCoverageJson` writes a JSON document with:

- `metadata`: procedure list with file/line and call edges
- `points`: statement and branch points with file/line
- `scopes`: per-scope `passed`, `should`, and `coverage` percent
  plus `stmtPassed`, `stmtShould`, `branchPassed`, `branchShould`

## Concurrency Notes (Nim-specific)

- **Threads**: use `captureScope()` and `runWithContext()` when creating threads so coverage is attributed to the correct scope.
- **Async**: compile with `-d:tobariAsync` and use `runWithContextAsync` to keep scope across awaits.

## Statement/Branch Coverage

Enable these with `-d:tobariLine` and `-d:tobariBranch`. Statement points are added at each statement boundary inside `{.tobari.}` procedures. Branch points are added at entry of `if/elif/else`, `case`, `while`, `for`, and `try/except/finally` bodies.

## Limitations

- Procedure coverage is always available; line/branch points require compile-time flags.
- Call graph is **static** and may over-approximate when using dynamic dispatch or dependency injection.
- Only procedures marked with `{.tobari.}` are tracked.
- Coverage state is **thread-local** in the current implementation; multi-thread aggregation is not automatic.

## License

Apache-2.0
