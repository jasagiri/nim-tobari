import std/[os]
import tobari

proc add(a, b: int): int {.tobari.} =
  if a > b:
    result = a + b
  else:
    result = a - b

proc runScenario(flag: bool) {.tobari.} =
  let x = if flag: 10 else: 3
  discard add(x, 5)

when isMainModule:
  initTobari()
  coverWithName("ScenarioA", proc() {.gcsafe.} = runScenario(true))
  coverWithName("ScenarioB", proc() {.gcsafe.} = runScenario(false))
  if not dirExists("tobari"):
    createDir("tobari")
  writeCoverageJson("tobari/tobari.cover.json")
  echo "wrote tobari/tobari.cover.json"
