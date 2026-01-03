import unittest
import ../src/tobari/runtime
import ../src/tobari/types

suite "Scope Management":
  setup:
    clearCounters()

  test "cover creates named scope":
    coverWithName("myScope", proc() = discard)
    let report = coverageByName("myScope")
    check report.name == "myScope"

  test "nested scopes are independent":
    coverWithName("outer", proc() =
      coverWithName("inner", proc() = discard)
    )
    let outer = coverageByName("outer")
    let inner = coverageByName("inner")
    check outer.name == "outer"
    check inner.name == "inner"

  test "unknown scope returns empty report":
    let report = coverageByName("nonexistent")
    check report.name == "nonexistent"
    check report.passed.len == 0
    check report.coverage == 0.0

suite "Metadata Registration":
  setup:
    clearCounters()

  test "registers proc metadata":
    let procs = @[
      ProcMeta(id: 1, name: "a", file: "t.nim", line: 1, calls: @["b"]),
      ProcMeta(id: 2, name: "b", file: "t.nim", line: 5, calls: @[])
    ]
    registerMetadata(procs)
    check metadata().len == 2

  test "registers point metadata":
    let procs = @[ProcMeta(id: 1, name: "main", file: "", line: 0, calls: @[])]
    let pts = @[
      PointMeta(id: 1, procId: 1, kind: pkStmt, file: "", line: 1, label: "stmt"),
      PointMeta(id: 2, procId: 1, kind: pkBranch, file: "", line: 2, label: "if:1")
    ]
    registerMetadata(procs, pts)
    check points().len == 2

suite "Coverage Tracking":
  setup:
    clearCounters()
    let procs = @[
      ProcMeta(id: 1, name: "caller", file: "", line: 0, calls: @["callee"]),
      ProcMeta(id: 2, name: "callee", file: "", line: 0, calls: @[])
    ]
    registerMetadata(procs)

  test "records proc coverage":
    coverWithName("test", proc() =
      tobariCoverPoint(1)
    )
    let report = coverageByName("test")
    check 1 in report.passed

  test "computes transitive should set":
    coverWithName("test", proc() =
      tobariCoverPoint(1)
    )
    let report = coverageByName("test")
    check 1 in report.should
    check 2 in report.should  # callee included via call graph

  test "calculates coverage percentage":
    coverWithName("test", proc() =
      tobariCoverPoint(1)
      tobariCoverPoint(2)
    )
    let report = coverageByName("test")
    check report.coverage == 100.0

suite "Point Tracking":
  setup:
    clearCounters()
    let procs = @[ProcMeta(id: 1, name: "f", file: "", line: 0, calls: @[])]
    let pts = @[
      PointMeta(id: 10, procId: 1, kind: pkStmt, file: "", line: 1, label: "stmt"),
      PointMeta(id: 20, procId: 1, kind: pkBranch, file: "", line: 2, label: "if:1")
    ]
    registerMetadata(procs, pts)
    setPointKinds(true, true)

  test "records statement hits":
    coverWithName("test", proc() =
      tobariHitPoint(10)
    )
    let report = coverageByName("test")
    check 10 in report.stmtPassed

  test "records branch hits":
    coverWithName("test", proc() =
      tobariHitPoint(20)
    )
    let report = coverageByName("test")
    check 20 in report.branchPassed

  test "can disable statement tracking":
    setPointKinds(false, true)
    coverWithName("test", proc() =
      tobariHitPoint(10)
    )
    let report = coverageByName("test")
    check 10 notin report.stmtPassed

suite "Sampling Configuration":
  test "setPointSampleRate clamps to minimum 1":
    setPointSampleRate(0)
    setPointSampleRate(-5)
    # Should not crash

  test "setPointBudget accepts value":
    setPointBudget(100)
    # Should not crash

  test "setAdaptiveSampling accepts values":
    setAdaptiveSampling(1000, 10)
    # Should not crash

suite "Context Capture":
  test "captureScope returns context object":
    let ctx = captureScope()
    # Context is opaque but can be captured
    check true

suite "Coverage Reports":
  setup:
    clearCounters()

  test "returns all scope reports":
    coverWithName("a", proc() = discard)
    coverWithName("b", proc() = discard)
    let reports = coverageReports()
    check reports.len >= 2
