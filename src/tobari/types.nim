import std/[json]

# Stable, serializable metadata for tooling and reports.
type
  ProcMeta* = object
    id*: int
    name*: string
    file*: string
    line*: int
    calls*: seq[string]

  PointKind* = enum
    pkStmt
    pkBranch

  PointMeta* = object
    id*: int
    procId*: int
    kind*: PointKind
    file*: string
    line*: int
    label*: string

  CoverageReport* = object
    name*: string
    passed*: seq[int]
    should*: seq[int]
    coverage*: float
    stmtPassed*: seq[int]
    stmtShould*: seq[int]
    branchPassed*: seq[int]
    branchShould*: seq[int]

proc procMetaToJson*(meta: ProcMeta): JsonNode =
  result = %*{
    "id": meta.id,
    "name": meta.name,
    "file": meta.file,
    "line": meta.line,
    "calls": meta.calls,
  }

proc pointMetaToJson*(meta: PointMeta): JsonNode =
  result = %*{
    "id": meta.id,
    "procId": meta.procId,
    "kind": $meta.kind,
    "file": meta.file,
    "line": meta.line,
    "label": meta.label,
  }

proc reportToJson*(report: CoverageReport): JsonNode =
  result = %*{
    "name": report.name,
    "passed": report.passed,
    "should": report.should,
    "coverage": report.coverage,
    "stmtPassed": report.stmtPassed,
    "stmtShould": report.stmtShould,
    "branchPassed": report.branchPassed,
    "branchShould": report.branchShould,
  }
