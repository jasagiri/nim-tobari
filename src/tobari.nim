import ./tobari/[types, runtime, metadata]
export types, runtime, metadata

# Call in the root module to register metadata and optionally emit it at build time.
template initTobari*() =
  const meta = tobariProcMetadata()
  const points = tobariPointMetadata()
  registerMetadata(meta, points)
  when tobariEmitPath.len > 0:
    tobariWriteMetadata(tobariEmitPath)
