import unittest
import std/json
import ../src/tobari/types

suite "ProcMeta":
  test "converts to JSON with all fields":
    let meta = ProcMeta(
      id: 1,
      name: "testProc",
      file: "test.nim",
      line: 10,
      calls: @["foo", "bar"]
    )
    let j = procMetaToJson(meta)
    check j["id"].getInt == 1
    check j["name"].getStr == "testProc"
    check j["file"].getStr == "test.nim"
    check j["line"].getInt == 10
    check j["calls"].len == 2

  test "handles empty calls":
    let meta = ProcMeta(id: 1, name: "empty", file: "", line: 0, calls: @[])
    let j = procMetaToJson(meta)
    check j["calls"].len == 0

suite "PointMeta":
  test "converts statement point to JSON":
    let point = PointMeta(
      id: 1,
      procId: 2,
      kind: pkStmt,
      file: "test.nim",
      line: 5,
      label: "stmt"
    )
    let j = pointMetaToJson(point)
    check j["id"].getInt == 1
    check j["procId"].getInt == 2
    check j["kind"].getStr == "pkStmt"

  test "converts branch point to JSON":
    let point = PointMeta(id: 2, procId: 1, kind: pkBranch, file: "", line: 0, label: "if:1")
    let j = pointMetaToJson(point)
    check j["kind"].getStr == "pkBranch"
    check j["label"].getStr == "if:1"

suite "CoverageReport":
  test "converts to JSON with coverage data":
    let report = CoverageReport(
      name: "test",
      passed: @[1, 2],
      should: @[1, 2, 3],
      coverage: 66.67,
      stmtPassed: @[10],
      stmtShould: @[10, 11],
      branchPassed: @[],
      branchShould: @[20]
    )
    let j = reportToJson(report)
    check j["name"].getStr == "test"
    check j["passed"].len == 2
    check j["should"].len == 3
    check j["coverage"].getFloat > 66.0

  test "handles empty report":
    let report = CoverageReport(name: "empty", passed: @[], should: @[], coverage: 0.0,
      stmtPassed: @[], stmtShould: @[], branchPassed: @[], branchShould: @[])
    let j = reportToJson(report)
    check j["coverage"].getFloat == 0.0
