when defined(tobariGrpcExample):
  import std/[asyncdispatch]
  import tobari
  import grpc

  type
    GreeterService* = ref object of Service

  proc SayHello*(self: GreeterService, ctx: Context, req: Message): Future[Message] {.async.} =
    let scope = ctx.metadata.getOrDefault("X-TOBARI-SCOPE", "")
    if scope.len == 0:
      return Message(payload: "hello")

    return await coverWithNameAsync(scope, proc(): Future[Message] {.async.} =
      return Message(payload: "hello")
    )

  when isMainModule:
    initTobari()
    let server = newGrpcServer()
    server.addService(new(GreeterService))
    echo "listening on 0.0.0.0:50051"
    waitFor server.serve(Port(50051))
else:
  {.error: "This example requires nim-grpc. Compile with -d:tobariGrpcExample and add the grpc dependency.".}
