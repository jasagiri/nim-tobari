import std/[os, strutils, json, tables, sets, sequtils, algorithm]

type
  PointInfo = object
    id: int
    kind: string
    file: string
    line: int
    label: string

  ScopeData = object
    name: string
    passed: HashSet[int]
    should: HashSet[int]
    stmtPassed: HashSet[int]
    stmtShould: HashSet[int]
    branchPassed: HashSet[int]
    branchShould: HashSet[int]

proc htmlEscape(value: string): string =
  result = value
  result = result.replace("&", "&amp;")
  result = result.replace("<", "&lt;")
  result = result.replace(">", "&gt;")
  result = result.replace("\"", "&quot;")
  result = result.replace("'", "&#39;")

proc usage(): string =
  """tobari (nim)

Commands:
  flags [--emit=PATH] [--line] [--branch] [--line-branch]
      Print Nim compile flags for Tobari instrumentation.
  report --in=PATH [--out=PATH] [--format=summary|html|lcov] [--scope=NAME|all] [--sources=PATHS]
      Generate reports from tobari.cover.json. PATHS is comma-separated.
  help
      Show this help.
"""

proc cmdFlags(args: seq[string]) =
  var emitPath = "tobari/tobari.json"
  var enableLine = false
  var enableBranch = false
  for arg in args:
    if arg.startsWith("--emit="):
      emitPath = arg.split("=", 1)[1]
    elif arg == "--line":
      enableLine = true
    elif arg == "--branch":
      enableBranch = true
    elif arg == "--line-branch":
      enableLine = true
      enableBranch = true
  var flags = @["-d:tobari", "-d:tobariEmitPath=" & emitPath]
  if enableLine:
    flags.add("-d:tobariLine")
  if enableBranch:
    flags.add("-d:tobariBranch")
  echo flags.join(" ")

proc parseIntSet(node: JsonNode): HashSet[int] =
  result = initHashSet[int]()
  if node.kind != JArray:
    return
  for item in node:
    if item.kind == JInt:
      result.incl(item.getInt())

proc parseScope(name: string, node: JsonNode): ScopeData =
  result.name = name
  result.passed = parseIntSet(node{"passed"})
  result.should = parseIntSet(node{"should"})
  result.stmtPassed = parseIntSet(node{"stmtPassed"})
  result.stmtShould = parseIntSet(node{"stmtShould"})
  result.branchPassed = parseIntSet(node{"branchPassed"})
  result.branchShould = parseIntSet(node{"branchShould"})

proc mergeScopes(scopes: seq[ScopeData]): ScopeData =
  result.name = "all"
  result.passed = initHashSet[int]()
  result.should = initHashSet[int]()
  result.stmtPassed = initHashSet[int]()
  result.stmtShould = initHashSet[int]()
  result.branchPassed = initHashSet[int]()
  result.branchShould = initHashSet[int]()
  for scope in scopes:
    for v in scope.passed.items: result.passed.incl(v)
    for v in scope.should.items: result.should.incl(v)
    for v in scope.stmtPassed.items: result.stmtPassed.incl(v)
    for v in scope.stmtShould.items: result.stmtShould.incl(v)
    for v in scope.branchPassed.items: result.branchPassed.incl(v)
    for v in scope.branchShould.items: result.branchShould.incl(v)

proc parsePoints(node: JsonNode): seq[PointInfo] =
  result = @[]
  if node.kind != JArray:
    return
  for item in node:
    result.add(PointInfo(
      id: item{"id"}.getInt(),
      kind: item{"kind"}.getStr(),
      file: item{"file"}.getStr(),
      line: item{"line"}.getInt(),
      label: item{"label"}.getStr(),
    ))

proc covPercent(passed, should: int): float =
  if should == 0:
    return 0.0
  (passed.float / should.float) * 100.0

proc buildLineMaps(points: seq[PointInfo], scope: ScopeData,
                   lineSets: var Table[string, HashSet[int]],
                   lineHits: var Table[string, Table[int, int]],
                   branchPoints: var Table[string, seq[(int, bool)]]) =
  for point in points:
    if point.kind == "pkStmt":
      if scope.stmtShould.contains(point.id):
        if not lineSets.hasKey(point.file):
          lineSets[point.file] = initHashSet[int]()
        lineSets[point.file].incl(point.line)
        if scope.stmtPassed.contains(point.id):
          if not lineHits.hasKey(point.file):
            lineHits[point.file] = initTable[int, int]()
          lineHits[point.file][point.line] = lineHits[point.file].getOrDefault(point.line, 0) + 1
    elif point.kind == "pkBranch":
      if scope.branchShould.contains(point.id):
        let hit = scope.branchPassed.contains(point.id)
        if not branchPoints.hasKey(point.file):
          branchPoints[point.file] = @[]
        branchPoints[point.file].add((point.line, hit))

proc resolveFilePath(path: string, roots: seq[string]): string =
  if path.len == 0:
    return ""
  if fileExists(path):
    return path
  let tail = splitFile(path).name & splitFile(path).ext
  for root in roots:
    let candidate = root / path
    if fileExists(candidate):
      return candidate
    let tailCandidate = root / tail
    if fileExists(tailCandidate):
      return tailCandidate
  ""

proc readLines(path: string): seq[string] =
  if path.len == 0:
    return @[]
  try:
    result = readFile(path).splitLines()
  except OSError:
    result = @[]

proc renderSummary(scope: ScopeData): string =
  let procCov = covPercent(scope.passed.len, scope.should.len)
  let stmtCov = covPercent(scope.stmtPassed.len, scope.stmtShould.len)
  let branchCov = covPercent(scope.branchPassed.len, scope.branchShould.len)
  result = """
Tobari Coverage Summary

""" &
    "Scope: " & scope.name & "\n" &
    "Procedures: " & $scope.passed.len & "/" & $scope.should.len &
    " (" & $procCov.formatFloat(ffDecimal, 2) & "% )\n" &
    "Statements: " & $scope.stmtPassed.len & "/" & $scope.stmtShould.len &
    " (" & $stmtCov.formatFloat(ffDecimal, 2) & "% )\n" &
    "Branches: " & $scope.branchPassed.len & "/" & $scope.branchShould.len &
    " (" & $branchCov.formatFloat(ffDecimal, 2) & "% )\n"

proc renderHtml(scope: ScopeData, points: seq[PointInfo], roots: seq[string]): string =
  var lineSets = initTable[string, HashSet[int]]()
  var lineHits = initTable[string, Table[int, int]]()
  var branchPoints = initTable[string, seq[(int, bool)]]()
  buildLineMaps(points, scope, lineSets, lineHits, branchPoints)

  var fileSet = initHashSet[string]()
  for key in lineSets.keys: fileSet.incl(key)
  for key in branchPoints.keys: fileSet.incl(key)
  var files = fileSet.toSeq
  files.sort()
  let procCov = covPercent(scope.passed.len, scope.should.len)
  let stmtCov = covPercent(scope.stmtPassed.len, scope.stmtShould.len)
  let branchCov = covPercent(scope.branchPassed.len, scope.branchShould.len)

  var rows: seq[string] = @[]
  var details: seq[string] = @[]
  for file in files:
    let lines = lineSets[file]
    let hits = lineHits.getOrDefault(file, initTable[int, int]())
    var lineHitCount = 0
    for line in lines.items:
      if hits.getOrDefault(line, 0) > 0:
        inc lineHitCount
    let lineTotal = lines.len
    let linePct = covPercent(lineHitCount, lineTotal)
    let branches = branchPoints.getOrDefault(file, @[])
    var branchHitCount = 0
    for item in branches:
      if item[1]: inc branchHitCount
    let branchTotal = branches.len
    let branchPct = covPercent(branchHitCount, branchTotal)
    rows.add("<tr><td>" & file & "</td><td>" & $lineHitCount & "/" & $lineTotal &
      " (" & $linePct.formatFloat(ffDecimal, 2) & "% )</td><td>" &
      $branchHitCount & "/" & $branchTotal & " (" & $branchPct.formatFloat(ffDecimal, 2) & "% )</td></tr>")

    let resolved = resolveFilePath(file, roots)
    let contents = readLines(resolved)
    var maxHit = 1
    for _, count in hits.pairs:
      if count > maxHit: maxHit = count

    var lineRows: seq[string] = @[]
    if contents.len == 0:
      var lineList = lines.toSeq
      lineList.sort()
      for line in lineList:
        let hitCount = hits.getOrDefault(line, 0)
        let status = if hitCount > 0: "hit" else: "miss"
        lineRows.add("<div class='code-line " & status & "'><span class='ln'>" & $line &
          "</span><span class='src'>(source unavailable)</span></div>")
    else:
      for idx, text in contents:
        let lineNo = idx + 1
        if lines.contains(lineNo):
          let hitCount = hits.getOrDefault(lineNo, 0)
          let status = if hitCount > 0: "hit" else: "miss"
          let ratio = min(1.0, hitCount.float / maxHit.float)
          let alpha = 0.15 + (ratio * 0.55)
          let bg = if hitCount > 0: "rgba(88, 149, 89, " & $alpha & ")" else: "rgba(185, 74, 72, 0.15)"
          lineRows.add("<div class='code-line " & status & "' style='background:" & bg & "'><span class='ln'>" &
            $lineNo & "</span><span class='src'>" & htmlEscape(text) & "</span></div>")
        else:
          lineRows.add("<div class='code-line neutral'><span class='ln'>" & $lineNo &
            "</span><span class='src'>" & htmlEscape(text) & "</span></div>")

    details.add("<details class='file-detail' open data-file='" & htmlEscape(file) & "'>" &
      "<summary>" & htmlEscape(file) & " — " & $lineHitCount & "/" & $lineTotal &
      " statements, " & $branchHitCount & "/" & $branchTotal & " branches</summary>" &
      "<div class='code-block'>" & lineRows.join("\n") & "</div></details>")

  var html: seq[string] = @[]
  html.add("<!DOCTYPE html>")
  html.add("<html lang=\"en\">")
  html.add("<head>")
  html.add("<meta charset=\"utf-8\" />")
  html.add("<title>Tobari Coverage Report</title>")
  html.add("<style>")
  html.add("body { font-family: \"Source Serif 4\", \"Merriweather\", serif; margin: 24px; color: #1f1d1a; background: #f7f2ea; }")
  html.add("h1 { margin-bottom: 4px; }")
  html.add(".summary { display: flex; gap: 16px; margin: 12px 0 24px; }")
  html.add(".card { background: #fff6e9; padding: 12px 16px; border: 1px solid #e8d9c6; border-radius: 10px; }")
  html.add("table { width: 100%; border-collapse: collapse; background: #fff; }")
  html.add("th, td { border-bottom: 1px solid #e8d9c6; padding: 10px; text-align: left; }")
  html.add("tr:hover { background: #fff2dc; }")
  html.add("input[type=text] { padding: 8px 10px; border-radius: 6px; border: 1px solid #d9c7b1; width: 320px; }")
  html.add(".file-detail { margin-top: 16px; background: #fff; border: 1px solid #e8d9c6; border-radius: 8px; padding: 6px 10px; }")
  html.add(".code-block { font-family: \"JetBrains Mono\", \"Fira Code\", monospace; font-size: 12px; line-height: 1.45; padding: 10px 4px; }")
  html.add(".code-line { display: grid; grid-template-columns: 60px 1fr; gap: 12px; padding: 2px 6px; }")
  html.add(".code-line .ln { color: #7c6c5e; text-align: right; }")
  html.add(".code-line.miss .ln { color: #a85654; }")
  html.add(".code-line.hit .ln { color: #3c6b3a; }")
  html.add(".code-line.neutral { opacity: 0.6; }")
  html.add("</style>")
  html.add("</head>")
  html.add("<body>")
  html.add("<h1>Tobari Coverage Report</h1>")
  html.add("<div>Scope: " & htmlEscape(scope.name) & "</div>")
  html.add("<div class=\"summary\">")
  html.add("  <div class=\"card\">Procedures<br><strong>" & $procCov.formatFloat(ffDecimal, 2) & "%</strong></div>")
  html.add("  <div class=\"card\">Statements<br><strong>" & $stmtCov.formatFloat(ffDecimal, 2) & "%</strong></div>")
  html.add("  <div class=\"card\">Branches<br><strong>" & $branchCov.formatFloat(ffDecimal, 2) & "%</strong></div>")
  html.add("</div>")
  html.add("<div>")
  html.add("  <label for=\"fileFilter\">Filter files:</label>")
  html.add("  <input id=\"fileFilter\" type=\"text\" placeholder=\"e.g. src/\" />")
  html.add("</div>")
  html.add("<table>")
  html.add("<thead><tr><th>File</th><th>Statement Coverage</th><th>Branch Coverage</th></tr></thead>")
  html.add("<tbody>")
  html.add(rows.join("\n"))
  html.add("</tbody>")
  html.add("</table>")
  html.add("<div class=\"details\">")
  html.add(details.join("\n"))
  html.add("</div>")
  html.add("<script>")
  html.add("const input = document.getElementById('fileFilter');")
  html.add("input.addEventListener('input', () => {")
  html.add("  const value = input.value.trim().toLowerCase();")
  html.add("  document.querySelectorAll('.file-detail').forEach(el => {")
  html.add("    const name = el.getAttribute('data-file').toLowerCase();")
  html.add("    el.style.display = name.includes(value) ? '' : 'none';")
  html.add("  });")
  html.add("});")
  html.add("</script>")
  html.add("</body>")
  html.add("</html>")
  result = html.join("\n")

proc renderLcov(scope: ScopeData, points: seq[PointInfo]): string =
  var lineSets = initTable[string, HashSet[int]]()
  var lineHits = initTable[string, Table[int, int]]()
  var branchPoints = initTable[string, seq[(int, bool)] ]()
  buildLineMaps(points, scope, lineSets, lineHits, branchPoints)

  var fileSet = initHashSet[string]()
  for key in lineSets.keys: fileSet.incl(key)
  for key in branchPoints.keys: fileSet.incl(key)
  var files = fileSet.toSeq
  files.sort()

  var outLines: seq[string] = @[]
  for file in files:
    outLines.add("TN:")
    outLines.add("SF:" & file)
    let lines = lineSets[file]
    var lineList = lines.toSeq
    lineList.sort()
    let hits = lineHits.getOrDefault(file, initTable[int, int]())
    var hitLines = 0
    for line in lineList:
      let count = hits.getOrDefault(line, 0)
      if count > 0: inc hitLines
      outLines.add("DA:" & $line & "," & $count)
    outLines.add("LF:" & $lineList.len)
    outLines.add("LH:" & $hitLines)

    let branches = branchPoints.getOrDefault(file, @[])
    var branchHitCount = 0
    var branchIndex = 0
    for item in branches:
      inc branchIndex
      let line = item[0]
      let hit = item[1]
      if hit: inc branchHitCount
      let taken = if hit: "1" else: "0"
      outLines.add("BRDA:" & $line & ",0," & $branchIndex & "," & taken)
    outLines.add("BRF:" & $branches.len)
    outLines.add("BRH:" & $branchHitCount)
    outLines.add("end_of_record")
  outLines.join("\n")

proc cmdReport(args: seq[string]) =
  var inPath = ""
  var outPath = ""
  var format = "summary"
  var scopeName = "all"
  var sources: seq[string] = @[]
  for arg in args:
    if arg.startsWith("--in="):
      inPath = arg.split("=", 1)[1]
    elif arg.startsWith("--out="):
      outPath = arg.split("=", 1)[1]
    elif arg.startsWith("--format="):
      format = arg.split("=", 1)[1]
    elif arg.startsWith("--scope="):
      scopeName = arg.split("=", 1)[1]
    elif arg.startsWith("--sources="):
      let raw = arg.split("=", 1)[1]
      sources = raw.split(",").mapIt(it.strip()).filterIt(it.len > 0)

  if inPath.len == 0:
    echo "--in=PATH is required"
    return

  let root = parseJson(readFile(inPath))
  let points = parsePoints(root{"points"})

  var scopes: seq[ScopeData] = @[]
  for key, value in root{"scopes"}.pairs:
    scopes.add(parseScope(key, value))

  var selected: ScopeData
  if scopeName == "all":
    selected = mergeScopes(scopes)
  else:
    var found = false
    for item in scopes:
      if item.name == scopeName:
        selected = item
        found = true
        break
    if not found:
      echo "scope not found: " & scopeName
      return

  var output = ""
  case format
  of "summary":
    output = renderSummary(selected)
  of "html":
    output = renderHtml(selected, points, sources)
  of "lcov":
    output = renderLcov(selected, points)
  else:
    echo "unknown format: " & format
    return

  if outPath.len == 0:
    echo output
  else:
    writeFile(outPath, output)

proc main() =
  let args = commandLineParams()
  if args.len == 0 or args[0] == "help" or args[0] == "-h" or args[0] == "--help":
    echo usage()
    return
  case args[0]
  of "flags":
    cmdFlags(args[1..^1])
  of "report":
    cmdReport(args[1..^1])
  else:
    echo usage()

when isMainModule:
  main()
