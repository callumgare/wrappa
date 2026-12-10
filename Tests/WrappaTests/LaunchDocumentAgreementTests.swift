import Foundation
import Testing
import WrappaLaunch

@testable import Wrappa

/// The launcher reads `launch.json` itself (`LaunchDocument`), apart from the planner's
/// `Plan` decoding, which it can't link: what one reads of a plan's launch, its stores and
/// its app, the other reads the same, so the two readers of one format can't drift. Run
/// on every `plan/` case that plans.
///
/// @see docs/building/planning.md § "Its schema"
func expectLaunchReadersAgree(_ plan: Plan, _ name: String) throws {
  let data = try JSONEncoder().encode(plan.launchJSON)
  let document = try LaunchDocument.decode(data)
  let decoded = try JSONDecoder().decode(Plan.self, from: data)
  switch (document.launch, decoded.launch?.form) {
  case (nil, nil): break
  case (.program(let path, let arguments)?, .program(let planned, let plannedArguments)?):
    #expect(path == planned, "\(name): the program")
    #expect(arguments == plannedArguments, "\(name): the arguments")
  case (.steps(let steps, let states, _)?, .steps(let planned, let plannedStates)?):
    #expect(steps.count == planned.count, "\(name): the steps")
    #expect(
      steps.compactMap { $0["keyword"]?.stringValue } == planned.map(\.keyword),
      "\(name): the steps' keywords")
    #expect(states == plannedStates, "\(name): the states")
  default:
    let read = String(describing: document.launch)
    Issue.record(
      "\(name): the launch reads as \(read) and as \(String(describing: decoded.launch))")
  }
  #expect(document.stores.count == decoded.stores.count, "\(name): the stores")
  for (store, planned) in zip(document.stores, decoded.stores) {
    #expect(store.names == planned.names, "\(name): a store's names")
    #expect(store.key == planned.key, "\(name): a store's key")
    #expect(store.retention == planned.retention.rawValue, "\(name): a store's retention")
    #expect(store.sharedBy == planned.sharedBy.rawValue, "\(name): a store's sharing")
    #expect(store.lock?.key == planned.lock?.key, "\(name): a store's lock")
    #expect(
      store.lock?.sharedBy == planned.lock?.sharedBy.rawValue, "\(name): a store's lock's sharing")
    #expect(store.launch == planned.launch, "\(name): whether the launch reads a store")
  }
  #expect(document.app.id == decoded.app.id, "\(name): the app's id")
  #expect(document.app.name == decoded.app.name, "\(name): the app's name")
}
