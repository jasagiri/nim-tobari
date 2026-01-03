import std/[asyncdispatch, os]
import tobari

type
  Message = object
    scope: string
    kind: string

proc handle(msg: Message) {.tobari.} =
  case msg.kind
  of "foo":
    discard
  of "bar":
    discard
  else:
    discard

proc process(msg: Message) {.async.} =
  if msg.scope.len == 0:
    handle(msg)
  else:
    await coverWithNameAsync(msg.scope, proc(): Future[void] {.async, gcsafe.} =
      handle(msg)
    )

proc run() {.async.} =
  await process(Message(scope: "ScenarioA", kind: "foo"))
  await process(Message(scope: "ScenarioB", kind: "bar"))
  await process(Message(scope: "", kind: "coverend"))

  if not dirExists("tobari"):
    createDir("tobari")
  writeCoverageJson("tobari/tobari.cover.json")

when isMainModule:
  initTobari()
  waitFor run()
