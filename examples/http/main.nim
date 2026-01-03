import std/[asyncdispatch, asynchttpserver, os, httpcore]
import tobari

proc compute(x: int): int {.tobari.} =
  if x mod 2 == 0:
    result = x * 2
  else:
    result = x + 1

proc routeFoo() {.tobari.} =
  discard compute(2)

proc routeBar() {.tobari.} =
  discard compute(3)

proc handleRequest(req: Request): Future[void] {.async, gcsafe.} =
  let values = seq[string](req.headers.getOrDefault("X-TOBARI-SCOPE", HttpHeaderValues(@[""])))
  let scope = if values.len > 0: values[0] else: ""

  if req.url.path == "/coverend":
    if not dirExists("tobari"):
      createDir("tobari")
    writeCoverageJson("tobari/tobari.cover.json")
    await req.respond(Http200, "written")
    return

  if scope.len == 0:
    await req.respond(Http200, "ok")
    return

  await coverWithNameAsync(scope, proc(): Future[void] {.async, gcsafe.} =
    case req.url.path
    of "/foo":
      routeFoo()
    of "/bar":
      routeBar()
    else:
      discard
    await req.respond(Http200, "ok")
  )

when isMainModule:
  initTobari()
  let server = newAsyncHttpServer()
  echo "listening on http://127.0.0.1:8080"
  let callback = proc (req: Request): Future[void] {.async, gcsafe, closure.} =
    await handleRequest(req)
  waitFor server.serve(Port(8080), callback)
