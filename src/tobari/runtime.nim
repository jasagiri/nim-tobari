import std/[tables, sets, locks, json, algorithm, sequtils]
when defined(tobariAsync):
  import std/asyncdispatch
import ./types

type
  ScopeId = uint64

  ScopeContext* = object
    stack: seq[ScopeId]

  ScopeData = object
    passed: HashSet[int]
    counts: Table[int, int]
    stmtPassed: HashSet[int]
    stmtCounts: Table[int, int]
    branchPassed: HashSet[int]
    branchCounts: Table[int, int]

var
  scopeLock {.threadvar.}: Lock
  scopes {.threadvar.}: Table[ScopeId, ScopeData]
  scopeNames {.threadvar.}: Table[ScopeId, string]
  nameToScopeId {.threadvar.}: Table[string, ScopeId]

  procMetadata {.threadvar.}: seq[ProcMeta]
  pointMetadata {.threadvar.}: seq[PointMeta]
  procNameToId {.threadvar.}: Table[string, int]
  procIdToCalls {.threadvar.}: Table[int, seq[int]]
  pointIdToMeta {.threadvar.}: Table[int, PointMeta]
  procIdToStmtPoints {.threadvar.}: Table[int, seq[int]]
  procIdToBranchPoints {.threadvar.}: Table[int, seq[int]]

  pointSampleRate {.threadvar.}: int
  pointBudget {.threadvar.}: int
  enableStmtPoints {.threadvar.}: bool
  enableBranchPoints {.threadvar.}: bool
  adaptiveMaxPoints {.threadvar.}: int
  adaptiveMaxRate {.threadvar.}: int
  scopeStack {.threadvar.}: seq[ScopeId]

proc initRuntime() =
  initLock(scopeLock)
  scopes = initTable[ScopeId, ScopeData]()
  scopeNames = initTable[ScopeId, string]()
  nameToScopeId = initTable[string, ScopeId]()
  procNameToId = initTable[string, int]()
  procIdToCalls = initTable[int, seq[int]]()
  pointIdToMeta = initTable[int, PointMeta]()
  procIdToStmtPoints = initTable[int, seq[int]]()
  procIdToBranchPoints = initTable[int, seq[int]]()
  pointSampleRate = 1
  pointBudget = 0
  enableStmtPoints = true
  enableBranchPoints = true
  adaptiveMaxPoints = 0
  adaptiveMaxRate = 0

initRuntime()

proc hashScopeName(name: string): ScopeId =
  # Stable enough for in-process usage.
  var h: uint64 = 1469598103934665603'u64
  for ch in name:
    h = h xor uint64(ch)
    h = h * 1099511628211'u64
  result = h

proc ensureScope(name: string): ScopeId {.gcsafe.} =
  withLock scopeLock:
    if nameToScopeId.hasKey(name):
      return nameToScopeId[name]
    let sid = hashScopeName(name)
    nameToScopeId[name] = sid
    scopeNames[sid] = name
    scopes[sid] = ScopeData(
      passed: initHashSet[int](),
      counts: initTable[int, int](),
      stmtPassed: initHashSet[int](),
      stmtCounts: initTable[int, int](),
      branchPassed: initHashSet[int](),
      branchCounts: initTable[int, int](),
    )
    return sid

proc currentScopeId(): ScopeId =
  if scopeStack.len == 0:
    return 0'u64
  scopeStack[^1]

proc captureScope*(): ScopeContext =
  result.stack = scopeStack

proc runWithContext*(ctx: ScopeContext, cb: proc()) =
  let prev = scopeStack
  scopeStack = ctx.stack
  try:
    cb()
  finally:
    scopeStack = prev

when defined(tobariAsync):
  proc runWithContextAsync*(ctx: ScopeContext, cb: proc(): Future[void] {.gcsafe.}): Future[void] {.async, gcsafe.} =
    let prev = scopeStack
    scopeStack = ctx.stack
    try:
      await cb()
    finally:
      scopeStack = prev

proc pushScope(name: string): ScopeId {.gcsafe.} =
  let sid = ensureScope(name)
  scopeStack.add(sid)
  sid

proc popScope() {.gcsafe.} =
  discard scopeStack.pop()

proc coverWithName*(name: string, cb: proc() {.gcsafe.}) {.gcsafe.} =
  discard pushScope(name)
  try:
    cb()
  finally:
    popScope()

when defined(tobariAsync):
  proc coverWithNameAsync*(name: string, cb: proc(): Future[void] {.gcsafe.}): Future[void] {.async, gcsafe.} =
    discard pushScope(name)
    try:
      await cb()
    finally:
      popScope()

template cover*(body: untyped) =
  coverWithName("default", proc() = body)

proc clearCounters*() =
  withLock scopeLock:
    for sid, data in scopes.mpairs:
      data.passed.clear()
      data.counts.clear()
      data.stmtPassed.clear()
      data.stmtCounts.clear()
      data.branchPassed.clear()
      data.branchCounts.clear()

proc tobariCoverPoint*(procId: int) =
  let sid = currentScopeId()
  if sid == 0'u64:
    return
  withLock scopeLock:
    var data = scopes.getOrDefault(sid, ScopeData(
      passed: initHashSet[int](),
      counts: initTable[int, int](),
      stmtPassed: initHashSet[int](),
      stmtCounts: initTable[int, int](),
      branchPassed: initHashSet[int](),
      branchCounts: initTable[int, int](),
    ))
    data.passed.incl(procId)
    data.counts[procId] = data.counts.getOrDefault(procId, 0) + 1
    scopes[sid] = data

proc tobariHitPoint*(pointId: int) =
  let sid = currentScopeId()
  if sid == 0'u64:
    return
  if not pointIdToMeta.hasKey(pointId):
    return
  let meta = pointIdToMeta[pointId]
  case meta.kind
  of pkStmt:
    if not enableStmtPoints:
      return
  of pkBranch:
    if not enableBranchPoints:
      return
  withLock scopeLock:
    var data = scopes.getOrDefault(sid, ScopeData(
      passed: initHashSet[int](),
      counts: initTable[int, int](),
      stmtPassed: initHashSet[int](),
      stmtCounts: initTable[int, int](),
      branchPassed: initHashSet[int](),
      branchCounts: initTable[int, int](),
    ))
    let totalPoints = data.stmtPassed.len + data.branchPassed.len
    if adaptiveMaxPoints > 0 and totalPoints > adaptiveMaxPoints:
      let suggested = max(2, totalPoints div adaptiveMaxPoints)
      if adaptiveMaxRate > 0:
        pointSampleRate = min(adaptiveMaxRate, suggested)
      else:
        pointSampleRate = suggested
    if pointSampleRate > 1 and (pointId mod pointSampleRate) != 0:
      return
    if pointBudget > 0:
      case meta.kind
      of pkStmt:
        if not data.stmtPassed.contains(pointId) and totalPoints >= pointBudget:
          return
      of pkBranch:
        if not data.branchPassed.contains(pointId) and totalPoints >= pointBudget:
          return
    case meta.kind
    of pkStmt:
      data.stmtPassed.incl(pointId)
      data.stmtCounts[pointId] = data.stmtCounts.getOrDefault(pointId, 0) + 1
    of pkBranch:
      data.branchPassed.incl(pointId)
      data.branchCounts[pointId] = data.branchCounts.getOrDefault(pointId, 0) + 1
    scopes[sid] = data

proc registerMetadata*(metadata: seq[ProcMeta], points: seq[PointMeta] = @[]) =
  procMetadata = metadata
  pointMetadata = points
  procNameToId.clear()
  procIdToCalls.clear()
  pointIdToMeta.clear()
  procIdToStmtPoints.clear()
  procIdToBranchPoints.clear()
  for meta in metadata:
    procNameToId[meta.name] = meta.id
  for meta in metadata:
    var deps: seq[int] = @[]
    for callName in meta.calls:
      if procNameToId.hasKey(callName):
        deps.add(procNameToId[callName])
    procIdToCalls[meta.id] = deps
  for point in points:
    pointIdToMeta[point.id] = point
    case point.kind
    of pkStmt:
      procIdToStmtPoints.mgetOrPut(point.procId, @[]).add(point.id)
    of pkBranch:
      procIdToBranchPoints.mgetOrPut(point.procId, @[]).add(point.id)

proc computeShould(passed: HashSet[int]): HashSet[int] =
  result = initHashSet[int]()
  var stack: seq[int] = @[]
  for id in passed.items:
    if not result.contains(id):
      result.incl(id)
      stack.add(id)
  while stack.len > 0:
    let id = stack.pop()
    if not procIdToCalls.hasKey(id):
      continue
    for dep in procIdToCalls[id]:
      if not result.contains(dep):
        result.incl(dep)
        stack.add(dep)

proc coverageByName*(name: string): CoverageReport =
  let sid = nameToScopeId.getOrDefault(name, 0'u64)
  if sid == 0'u64:
    return CoverageReport(
      name: name,
      passed: @[],
      should: @[],
      coverage: 0.0,
      stmtPassed: @[],
      stmtShould: @[],
      branchPassed: @[],
      branchShould: @[],
    )
  let data = scopes.getOrDefault(sid, ScopeData(
    passed: initHashSet[int](),
    counts: initTable[int, int](),
    stmtPassed: initHashSet[int](),
    stmtCounts: initTable[int, int](),
    branchPassed: initHashSet[int](),
    branchCounts: initTable[int, int](),
  ))
  let should = computeShould(data.passed)
  let passedList = data.passed.toSeq.sorted()
  let shouldList = should.toSeq.sorted()
  var cov = 0.0
  if shouldList.len > 0:
    cov = (passedList.len.float / shouldList.len.float) * 100.0
  var stmtShouldSet = initHashSet[int]()
  var branchShouldSet = initHashSet[int]()
  for procId in should.items:
    for pid in procIdToStmtPoints.getOrDefault(procId, @[]):
      stmtShouldSet.incl(pid)
    for pid in procIdToBranchPoints.getOrDefault(procId, @[]):
      branchShouldSet.incl(pid)
  CoverageReport(
    name: name,
    passed: passedList,
    should: shouldList,
    coverage: cov,
    stmtPassed: data.stmtPassed.toSeq.sorted(),
    stmtShould: stmtShouldSet.toSeq.sorted(),
    branchPassed: data.branchPassed.toSeq.sorted(),
    branchShould: branchShouldSet.toSeq.sorted(),
  )

proc coverageReports*(): seq[CoverageReport] =
  var names: seq[string] = @[]
  withLock scopeLock:
    for _, name in scopeNames.pairs:
      names.add(name)
  result = @[]
  for name in names:
    result.add(coverageByName(name))

proc writeCoverageJson*(path: string) =
  var root = newJObject()
  var meta = newJArray()
  for item in procMetadata:
    meta.add(procMetaToJson(item))
  root["metadata"] = meta
  var points = newJArray()
  for item in pointMetadata:
    points.add(pointMetaToJson(item))
  root["points"] = points

  var scopesJson = newJObject()
  for report in coverageReports():
    scopesJson[report.name] = reportToJson(report)
  root["scopes"] = scopesJson

  writeFile(path, $root)

proc metadata*( ): seq[ProcMeta] =
  procMetadata

proc points*( ): seq[PointMeta] =
  pointMetadata

proc setPointSampleRate*(rate: int) =
  if rate < 1:
    pointSampleRate = 1
  else:
    pointSampleRate = rate

proc setPointBudget*(maxPoints: int) =
  pointBudget = maxPoints

proc setPointKinds*(stmtPoints, branchPoints: bool) =
  enableStmtPoints = stmtPoints
  enableBranchPoints = branchPoints

proc setAdaptiveSampling*(maxPoints, maxRate: int) =
  adaptiveMaxPoints = maxPoints
  adaptiveMaxRate = maxRate
