import Testing
import WrappaSyntax

@testable import WrappaPlanner

/// The problems binding a `.wap` file finds, as `check@line`.
private func bound(_ text: String) -> [String] {
  let tree = Parser.parse(text, file: "app.wap", signatures: Signatures())
  #expect(tree.problems.isEmpty, "\(tree.problems)")
  return Binder.bind(tree).problems.map { "\($0.check)@\($0.location?.line ?? 0)" }
}

/// @see docs/wrapp/blocks-and-scope.md § "Body contexts"
@Suite struct ContextTests {
  @Test func aKeywordExistsOnlyInTheContextsThatTakeIt() {
    #expect(bound("STAGE a\n  FIELD x\nEND") == ["wrong-context@2"])
    #expect(bound("REGISTER KIND k\n  FIELD x\n  RUN true\nEND") == ["wrong-context@3"])
  }

  @Test func aParamComesFirstInASignature() {
    #expect(bound("PARAM top --option\nRUN true") == [])
    #expect(bound("RUN true\nPARAM late") == ["wrong-context@2"])
    #expect(
      bound("REGISTER INSTRUCTION i\n  PARAM a\n  RUN true\n  PARAM b\nEND") == ["wrong-context@4"])
    #expect(bound("REGISTER UNPACKER\n  PARAM a\nEND") == ["wrong-context@2"])
  }

  /// @see docs/extensions/extension-points.md § "Its options" - a runner's PARAMs are only options
  @Test func aCommandRunnersParamsAreOptions() {
    #expect(
      bound("REGISTER COMMAND-RUNNER --match=^x\n  PARAM a --option\n  PARAM b\nEND") == [
        "wrong-context@3"
      ])
  }

  /// @see docs/wrapp/instructions/signal.md § "SIGNAL"
  @Test func aSignalHoldsItsParamsThenOneOnThenFields() {
    #expect(bound("SIGNAL s\n  PARAM p --kind=process\n  ON PROCESS p --end\n  FIELD f\nEND") == [])
    #expect(bound("SIGNAL s\n  FIELD f\n  ON MANUAL TRIGGER\nEND") == ["wrong-context@2"])
    #expect(bound("SIGNAL s\n  ON MANUAL TRIGGER\n  ON MANUAL TRIGGER\nEND") == ["wrong-context@3"])
    #expect(bound("SIGNAL s\n  ON MANUAL TRIGGER\n  PARAM p\nEND") == ["wrong-context@3"])
  }

  @Test func aBuildsOnBodyHoldsOnlyTriggersAndIfs() {
    let text =
      "SIGNAL s ON MANUAL TRIGGER\nON SIGNAL s\n  IF a\n    TRIGGER s\n  END\n  SET x = 1\nEND"
    #expect(bound(text) == ["wrong-context@6"])
  }

  @Test func anOnsBodyNeverHoldsAnOn() {
    #expect(
      bound("LAUNCH\n  ON CONDITION a\n    ON CONDITION b\n    END\n  END\nEND") == [
        "wrong-context@3"
      ])
  }

  @Test func aLaunchNeverHoldsALaunchALayerHintOrAStage() {
    let text = "LAUNCH\n  LAUNCH x\n  LAYER-HINT\n  END\n  ADD a b\n  APP --name=x\nEND"
    #expect(
      bound(text) == ["wrong-context@2", "wrong-context@3", "wrong-context@5", "wrong-context@6"])
  }

  /// @see docs/wrapp/instructions/on.md § "`ON BUILD END`"
  @Test func aBuildsEndHoldsStepsButNoDeclarationOrRecord() {
    let text =
      "ON BUILD END\n  RUN true\n  SET x = 1\n  CONST c = 1\n  APP --name=x\n  LAUNCH x\nEND"
    #expect(bound(text) == ["wrong-context@4", "wrong-context@5", "wrong-context@6"])
    #expect(bound("LAUNCH\n  ON BUILD END\n  END\nEND") == ["wrong-context@2"])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "Plain blocks"
  @Test func loopsTryAndBreakAreLaunchOnly() {
    #expect(bound("WHILE a\nEND\nTRY\nEND") == ["wrong-context@1", "wrong-context@3"])
    #expect(bound("LAUNCH\n  BREAK\n  FOR x IN [1]\n    BREAK\n  END\nEND") == ["wrong-context@2"])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "In a `REPEAT`, `WHILE` or `TRY`"
  @Test func aLoopsBodyDeclaresNothing() {
    #expect(bound("FOR x IN [1]\n  CONST c = 1\nEND") == ["wrong-context@2"])
    #expect(bound("LAUNCH\n  TRY\n    CONST c = 1\n  END\nEND") == [])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "Scope blocks"
  @Test func aStageIsOnlyAtTheTopLevelAndARegisterNeverInAnIf() {
    #expect(bound("IF a\n  STAGE s\n  END\nEND") == ["wrong-context@2"])
    #expect(bound("FOR x IN [1]\n  USE ./m.wap\nEND") == ["wrong-context@2"])
    #expect(bound("LAYER-HINT\n  REGISTER INSTRUCTION i\n  END\nEND") == [])
    #expect(bound("LAYER-HINT\n  LAYER-HINT\n  END\nEND") == ["wrong-context@2"])
  }

  /// @see docs/wrapp/instructions/return.md § "RETURN"
  @Test func aReturnIsACustomInstructionsAndReadsAsTheNodeItReturns() {
    let text =
      "REGISTER INSTRUCTION busy\n  RETURN SIGNAL\n    PARAM p --kind=process\n    ON PROCESS p --end\n  END\nEND"
    #expect(bound(text) == [])
    #expect(bound("RETURN x") == ["wrong-context@1"])
    #expect(bound("REGISTER INSTRUCTION s\n  RETURN STORE --retention=cache --key=k\nEND") == [])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "Body contexts" - a code instruction's signature says build and/or launch
  @Test func aCodeInstructionIsWhereItsSignatureSays() {
    #expect(
      bound("LAUNCH\n  RUN true\n  EDIT x --ini=a.b=c\n  START sleep 1 AS s\n  STOP s\nEND") == [])
  }
}

/// @see docs/cli/lint.md § "What it checks"
@Suite struct SlotTests {
  @Test func optionsAndArgumentsAreChecked() {
    #expect(bound("STORE s --retention=forever") == ["wrong-kind@1"])
    #expect(bound("STOP not/a/name") == ["wrong-kind@1"])
    #expect(bound("CONST c --kind=text --kind=number = 1") == ["repeated-option@1"])
    #expect(bound("REGISTER PATH-SCHEME gog --to=x") == ["missing-option@1"])
    #expect(bound("STAGE a b\nEND") == ["wrong-argument-count@1"])
    #expect(bound("FOR x OF [1]\nEND") == ["wrong-argument-count@1"])
  }

  /// @see docs/wrapp/syntax.md § "Handles and values"
  @Test func aValueReadIntoAWordIsLeftToPlanning() {
    #expect(bound("EDIT x --create=${param.create}") == [])
  }

  /// @see docs/wrapp/syntax.md § "After `=`"
  @Test func anEqualsNeedsSpaces() {
    #expect(bound("SET mode=\"b\"") == ["equals-without-spaces@1"])
    #expect(bound("MOUNT bind --source=a --target=b AS m") == [])
    #expect(bound("CONST c") == ["missing-assignment@1"])
    #expect(bound("APP --name=x = 1") == ["unexpected-assignment@1"])
  }

  /// @see docs/wrapp/instructions/register.md § "REGISTER INSTRUCTION"
  @Test func aCustomInstructionIsGivenItsParams() {
    let text =
      "REGISTER INSTRUCTION patch\n  PARAM id\n  PARAM fast --option --kind=bool\n  RUN true\nEND\n"
    #expect(bound(text + "PATCH a --fast") == [])
    #expect(bound(text + "PATCH") == ["wrong-argument-count@6"])
    #expect(bound(text + "PATCH a b --slow") == ["unknown-option@6", "wrong-argument-count@6"])
    #expect(bound(text + "PATCH a --fast=maybe") == ["wrong-kind@6"])
    #expect(bound("FROBNICATE x") == ["unknown-instruction@1"])
    #expect(bound("REGISTER FROB x") == ["unknown-instruction@1"])
  }

  @Test func aUseNothingCanCheckYetIsListed() {
    let tree = Parser.parse(
      "USE wine\nWINE::PREFIX --create\nREGISTER INSTRUCTION x tools/x\nX 1",
      file: "app.wap", signatures: Signatures())
    let bound = Binder.bind(tree)
    #expect(bound.problems.isEmpty)
    #expect(bound.unchecked.map(\.location.line) == [2, 4])
  }
}

/// What the M2a review found.
@Suite struct ReviewTests {
  /// @see docs/extensions/extension-points.md § "Its options"
  @Test func optionsSomeoneElseDeclaresAreUncheckedNotRefused() {
    let tree = Parser.parse(
      "REGISTER COMMAND-RUNNER --match=^wine\n  PARAM prefix --option\n  RUN true\nEND\n"
        + "RUN --prefix=x wine foo\nEDIT x --registry=y\nSTART --opt sleep 1",
      file: "app.wap", signatures: Signatures())
    let bound = Binder.bind(tree)
    #expect(bound.problems.isEmpty, "\(bound.problems)")
    // A RUN's or START's is checked by the planner against the runner that runs its
    // command, and EDIT's against the editors registered, so neither is listed
    // (docs/wrapp/instructions/edit.md § "EDIT").
    #expect(bound.unchecked.isEmpty)
  }

  /// @see docs/wrapp/instructions/return.md § "RETURN"
  @Test func aReturnMayUseAnInstructionThatReturnsOne() {
    let still =
      "REGISTER INSTRUCTION still-signal\n  PARAM still-for --option --default=5s\n  RETURN SIGNAL\n"
      + "    ON MANUAL TRIGGER\n  END\nEND\n"
    #expect(
      bound(
        still + "REGISTER INSTRUCTION b\n  RETURN --kind=signal STILL-SIGNAL --still-for=10s\nEND")
        == [])
    #expect(
      bound(still + "REGISTER INSTRUCTION b\n  RETURN STILL-SIGNAL --slow\nEND") == [
        "unknown-option@8"
      ])
    #expect(bound("REGISTER INSTRUCTION b\n  RETURN x y\nEND") == ["wrong-argument-count@2"])
    #expect(bound("REGISTER INSTRUCTION b\n  RETURN --kinds=x y\nEND") == ["unknown-option@2"])
  }

  /// @see docs/wrapp/instructions/mount.md § "MOUNT"
  @Test func aMountsTypeIsItsArgumentAndItsSettingsOptions() {
    #expect(bound("MOUNT wine::drive --letter=d --cdrom --source=a --source=b AS d") == [])
    #expect(bound("MOUNT") == ["wrong-argument-count@1"])
    #expect(bound("MOUNT bind extra --source=a") == ["wrong-argument-count@1"])
    #expect(bound("MOUNT bind --type=store") == ["unknown-option@1"])
    #expect(
      bound("MOUNT = {type: \"bind\"}") == ["unexpected-assignment@1", "wrong-argument-count@1"])
  }

  /// @see docs/wrapp/instructions/signal.md § "SIGNAL"
  @Test func aSignalNamesAWatcherThatCanArmIt() {
    #expect(bound("SIGNAL s\n  FIELD f\nEND") == ["wrong-context@2", "missing-watcher@1"])
    #expect(bound("SIGNAL s ON") == ["wrong-argument-count@1"])
    #expect(bound("SIGNAL s ON BUILD END") == ["wrong-context@1"])
    #expect(
      bound("SIGNAL s\n  PARAM p\n  ON MANUAL TRIGGER\nEND") == ["manual-trigger-with-params@3"])
  }

  /// @see docs/modules/overview.md § "Its params"
  /// @see docs/extensions/extension-points.md § "Its options"
  @Test func paramsAndUsesTheChecksList() {
    #expect(
      bound("PARAM checksum --option\nPARAM p --kind=process") == [
        "wrong-context@1", "wrong-context@2",
      ])
    #expect(
      bound("REGISTER COMMAND-RUNNER --match=^x\n  PARAM network --option\nEND") == [
        "reserved-option@2"
      ])
    #expect(bound("USE ./m.wap DIRECTLY AS m") == ["wrong-argument-count@1"])
    #expect(bound("REGISTER EDITOR ./e") == ["missing-option@1"])
  }

  /// @see docs/cli/module.md § "wrappa module" - --format, --help and --allow-path are wrappa's, so a tool can't declare any of them, nor a module a param of their names
  @Test func aModulesParamIsntNamedWhatWrappaModuleTakes() {
    #expect(bound("PARAM allow-path --option") == ["wrong-context@1"])
    #expect(bound("PARAM help\nPARAM format") == ["wrong-context@1", "wrong-context@2"])
  }

  /// @see docs/extensions/extension-points.md § "REGISTER TOOL" - it's registered at a file's top level; one registered anywhere else (a stage, a block) fails lint
  @Test func aToolIsRegisteredAtAFilesTopLevel() {
    #expect(bound("REGISTER TOOL audit bin/tools") == [])
    #expect(bound("STAGE s\n  REGISTER TOOL audit bin/tools\nEND") == ["wrong-context@2"])
    #expect(bound("LAUNCH\n  REGISTER TOOL audit bin/tools\nEND") == ["wrong-context@2"])
    #expect(
      bound("REGISTER INSTRUCTION X\n  REGISTER TOOL audit bin/tools\nEND") == [
        "wrong-context@2"
      ])
  }

  /// @see docs/wrapp/blocks-and-scope.md § "In a `REPEAT`, `WHILE` or `TRY`"
  @Test func aLoopsBodyMaySet() {
    #expect(bound("LAUNCH\n  STATE n = 0\n  WHILE true\n    SET n = 1\n  END\nEND") == [])
    #expect(bound("FOR x IN [1]\n  SET n = 1\nEND") == [])
  }

  @Test func blocksNestedTooDeepAreRefused() {
    let text =
      Array(repeating: "IF a", count: 200).joined(separator: "\n") + "\n"
      + Array(repeating: "END", count: 200).joined(separator: "\n")
    #expect(bound(text) == ["too-deep@65"])
  }

  @Test func anOnsWhereNamesItsWatcherLine() {
    let tree = Parser.parse(
      "LAUNCH\n  ON SIGNAL a\n    ON SIGNAL b\n    END\n  END\nEND", file: "W",
      signatures: Signatures())
    let message = Binder.bind(tree).problems.first?.message ?? ""
    #expect(message.contains("as a SIGNAL block's watcher line"))
  }
}
