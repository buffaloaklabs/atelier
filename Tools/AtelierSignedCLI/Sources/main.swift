// The same entry point as `Sources/atelier/main.swift`, in a signed bundle that carries the Private Cloud Compute
// entitlement.
import AtelierCLIKit

await AtelierCommand.withLiveParts { await AtelierCommand.start() }
