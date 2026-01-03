import std/[tables, sets, sequtils, json, algorithm]
import macros
import ./types

const
  tobariEmitPath* {.strdefine.}: string = ""
  enableLine = defined(tobariLine)
  enableBranch = defined(tobariBranch)

var
  nextProcId {.compileTime.} = 1
  procMetaList {.compileTime.}: seq[ProcMeta] = @[]
  nextPointId {.compileTime.} = 1
  pointMetaList {.compileTime.}: seq[PointMeta] = @[]

proc newPointMeta(procId: int, kind: PointKind, info: LineInfo, label: string): int {.compileTime.} =
  let pid = nextPointId
  inc nextPointId
  pointMetaList.add(PointMeta(
    id: pid,
    procId: procId,
    kind: kind,
    file: info.filename,
    line: info.line,
    label: label,
  ))
  pid

proc collectCalls(n: NimNode, targets: var HashSet[string]) =
  case n.kind
  of nnkCall, nnkCommand:
    if n.len > 0:
      let target = n[0]
      case target.kind
      of nnkSym, nnkIdent:
        targets.incl(repr(target))
      else:
        discard
  else:
    discard
  for child in n:
    collectCalls(child, targets)

proc addStmtPoint(n: NimNode, procId: int): NimNode =
  if not enableLine:
    return n
  let pid = newPointMeta(procId, pkStmt, n.lineInfoObj, "stmt")
  let coverCall = quote do:
    when defined(tobariLine):
      tobariHitPoint(`pid`)
  result = newStmtList(coverCall, n)

proc addBranchPoint(n: NimNode, procId: int, label: string): NimNode =
  if not enableBranch:
    return n
  let pid = newPointMeta(procId, pkBranch, n.lineInfoObj, label)
  let coverCall = quote do:
    when defined(tobariBranch):
      tobariHitPoint(`pid`)
  result = newStmtList(coverCall, n)

proc instrumentStmtList(n: NimNode, procId: int): NimNode

proc instrumentNode(n: NimNode, procId: int): NimNode =
  case n.kind
  of nnkStmtList:
    result = instrumentStmtList(n, procId)
  of nnkIfStmt:
    var newIf = newNimNode(nnkIfStmt)
    var branchIndex = 0
    for branch in n:
      inc branchIndex
      if branch.kind == nnkElifBranch:
        let cond = branch[0]
        let body = instrumentStmtList(branch[1], procId)
        let labeled = addBranchPoint(body, procId, "if:" & $branchIndex)
        newIf.add(newTree(nnkElifBranch, cond, labeled))
      elif branch.kind == nnkElse:
        let body = instrumentStmtList(branch[0], procId)
        let labeled = addBranchPoint(body, procId, "else")
        newIf.add(newTree(nnkElse, labeled))
    result = newIf
  of nnkCaseStmt:
    var newCase = newNimNode(nnkCaseStmt)
    newCase.add(n[0])
    var branchIndex = 0
    for i in 1 ..< n.len:
      let branch = n[i]
      inc branchIndex
      if branch.kind == nnkOfBranch:
        let body = instrumentStmtList(branch[^1], procId)
        let labeled = addBranchPoint(body, procId, "case:" & $branchIndex)
        var newBranch = newNimNode(nnkOfBranch)
        for j in 0 ..< branch.len - 1:
          newBranch.add(branch[j])
        newBranch.add(labeled)
        newCase.add(newBranch)
      elif branch.kind == nnkElse:
        let body = instrumentStmtList(branch[0], procId)
        let labeled = addBranchPoint(body, procId, "case:else")
        newCase.add(newTree(nnkElse, labeled))
    result = newCase
  of nnkWhileStmt:
    let cond = n[0]
    let body = instrumentStmtList(n[1], procId)
    let labeled = addBranchPoint(body, procId, "while")
    result = newTree(nnkWhileStmt, cond, labeled)
  of nnkForStmt:
    var newFor = newNimNode(nnkForStmt)
    for i in 0 ..< n.len - 1:
      newFor.add(n[i])
    let body = instrumentStmtList(n[^1], procId)
    let labeled = addBranchPoint(body, procId, "for")
    newFor.add(labeled)
    result = newFor
  of nnkTryStmt:
    var newTry = newNimNode(nnkTryStmt)
    let mainBody = instrumentStmtList(n[0], procId)
    newTry.add(mainBody)
    var branchIndex = 0
    for i in 1 ..< n.len:
      let branch = n[i]
      inc branchIndex
      if branch.kind == nnkExceptBranch:
        let body = instrumentStmtList(branch[^1], procId)
        let labeled = addBranchPoint(body, procId, "except:" & $branchIndex)
        var newBranch = newNimNode(nnkExceptBranch)
        for j in 0 ..< branch.len - 1:
          newBranch.add(branch[j])
        newBranch.add(labeled)
        newTry.add(newBranch)
      elif branch.kind == nnkFinally:
        let body = instrumentStmtList(branch[0], procId)
        let labeled = addBranchPoint(body, procId, "finally")
        newTry.add(newTree(nnkFinally, labeled))
      elif branch.kind == nnkElse:
        let body = instrumentStmtList(branch[0], procId)
        let labeled = addBranchPoint(body, procId, "try:else")
        newTry.add(newTree(nnkElse, labeled))
    result = newTry
  of nnkBlockStmt:
    result = newTree(nnkBlockStmt, n[0], instrumentStmtList(n[1], procId))
  of nnkStmtListExpr:
    var newExpr = newNimNode(nnkStmtListExpr)
    newExpr.add(instrumentStmtList(n[0], procId))
    for i in 1 ..< n.len:
      newExpr.add(n[i])
    result = newExpr
  else:
    result = n

proc instrumentStmtList(n: NimNode, procId: int): NimNode =
  result = newStmtList()
  for stmt in n:
    let instrumented = instrumentNode(stmt, procId)
    result.add(addStmtPoint(instrumented, procId))

macro tobari*(n: untyped): untyped =
  if n.kind != nnkProcDef:
    return n

  let info = n.lineInfoObj
  let fileName = info.filename
  let lineNum = info.line

  let procName = repr(n.name)
  var calls = initHashSet[string]()
  collectCalls(n.body, calls)

  let procId = nextProcId
  inc nextProcId

  procMetaList.add(ProcMeta(
    id: procId,
    name: procName,
    file: fileName,
    line: lineNum,
    calls: calls.toSeq.sorted(),
  ))

  var newBody = instrumentStmtList(n.body, procId)
  let coverCall = quote do:
    when defined(tobari):
      tobariCoverPoint(`procId`)
  newBody = newStmtList(coverCall, newBody)
  result = n
  result.body = newBody

macro tobariProcMetadata*(): untyped =
  result = newNimNode(nnkPrefix)
  result.add(ident"@")
  let elems = newNimNode(nnkBracket)
  result.add(elems)
  for meta in procMetaList:
    elems.add(newTree(nnkObjConstr, ident"ProcMeta",
      newTree(nnkExprColonExpr, ident"id", newLit(meta.id)),
      newTree(nnkExprColonExpr, ident"name", newLit(meta.name)),
      newTree(nnkExprColonExpr, ident"file", newLit(meta.file)),
      newTree(nnkExprColonExpr, ident"line", newLit(meta.line)),
      newTree(nnkExprColonExpr, ident"calls", newLit(meta.calls)),
    ))

macro tobariPointMetadata*(): untyped =
  result = newNimNode(nnkPrefix)
  result.add(ident"@")
  let elems = newNimNode(nnkBracket)
  result.add(elems)
  for meta in pointMetaList:
    elems.add(newTree(nnkObjConstr, ident"PointMeta",
      newTree(nnkExprColonExpr, ident"id", newLit(meta.id)),
      newTree(nnkExprColonExpr, ident"procId", newLit(meta.procId)),
      newTree(nnkExprColonExpr, ident"kind", newLit(meta.kind)),
      newTree(nnkExprColonExpr, ident"file", newLit(meta.file)),
      newTree(nnkExprColonExpr, ident"line", newLit(meta.line)),
      newTree(nnkExprColonExpr, ident"label", newLit(meta.label)),
    ))

macro tobariWriteMetadata*(path: static[string]): untyped =
  if path.len == 0:
    return newStmtList()
  var procNodes = newNimNode(nnkPrefix)
  procNodes.add(ident"@")
  let procElems = newNimNode(nnkBracket)
  procNodes.add(procElems)
  for meta in procMetaList:
    procElems.add(newTree(nnkObjConstr, ident"ProcMeta",
      newTree(nnkExprColonExpr, ident"id", newLit(meta.id)),
      newTree(nnkExprColonExpr, ident"name", newLit(meta.name)),
      newTree(nnkExprColonExpr, ident"file", newLit(meta.file)),
      newTree(nnkExprColonExpr, ident"line", newLit(meta.line)),
      newTree(nnkExprColonExpr, ident"calls", newLit(meta.calls)),
    ))
  var pointNodes = newNimNode(nnkPrefix)
  pointNodes.add(ident"@")
  let pointElems = newNimNode(nnkBracket)
  pointNodes.add(pointElems)
  for meta in pointMetaList:
    pointElems.add(newTree(nnkObjConstr, ident"PointMeta",
      newTree(nnkExprColonExpr, ident"id", newLit(meta.id)),
      newTree(nnkExprColonExpr, ident"procId", newLit(meta.procId)),
      newTree(nnkExprColonExpr, ident"kind", newLit(meta.kind)),
      newTree(nnkExprColonExpr, ident"file", newLit(meta.file)),
      newTree(nnkExprColonExpr, ident"line", newLit(meta.line)),
      newTree(nnkExprColonExpr, ident"label", newLit(meta.label)),
    ))
  result = quote do:
    static:
      let procData = `procNodes`
      let pointData = `pointNodes`
      var meta = newJArray()
      for item in procData:
        meta.add(procMetaToJson(item))
      var points = newJArray()
      for item in pointData:
        points.add(pointMetaToJson(item))
      var root = newJObject()
      root["metadata"] = meta
      root["points"] = points
      writeFile(`path`, $root)
