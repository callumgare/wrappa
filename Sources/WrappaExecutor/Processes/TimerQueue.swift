import Foundation

/// The queue wrappa's timers fire on: a time limit, a grace before `SIGKILL`, a pause in a
/// loop. A serial queue of its own is overcommit, so it's given a thread even when every
/// CPU is busy, where `DispatchQueue.global()`'s work can wait far past its deadline: a
/// `RUN --timeout=1s` was seen to outlive a 30 s program on a loaded 3-core Mac. What runs
/// on it must be short and never block.
package let timerQueue = DispatchQueue(label: "wrappa.timers", qos: .userInitiated)
