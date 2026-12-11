// wrappa-rosetta-handler: the rosetta module's handlers as a program, as a third party
// would build them, which the handlers/rosetta-both-ways-* cases play an exchange with, to
// compare with the same types served in-process. Test-only, never a product; `swift test`
// builds it beside the test bundles.
// docs/implementation-notes.md § "Testing core modules".
import WrappaRosettaHandlers

await RosettaHandlers.main()
