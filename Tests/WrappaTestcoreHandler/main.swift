// wrappa-testcore-handler: testcore's handlers as a program, as a third party would build
// them, which the handlers/core-both-ways-* cases play an exchange with, to compare with
// the same types served in-process. Test-only, never a product; `swift test` builds it
// beside the test bundles.
// docs/testing.md § "testcore and the modules' stand-ins".
#if DEBUG
  import WrappaTestcoreHandlers

  await TestcoreHandlers.main()
#endif
