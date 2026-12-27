package import Foundation

@MainActor
package protocol Clock: AnyObject {
  var now: Moment { get }
  /// Calls `action` once after `delay` seconds, counted while the Mac sleeps too. Replaces the call that was planned.
  func call(after delay: TimeInterval?, _ action: @escaping @MainActor () -> Void)
}

/// Keeps the Mac awake for as long as it should be, and knows from macOS whether it is.
@MainActor
package final class Keeper {
  package enum State: Sendable, Equatable {
    case off
    case awake(End)
    /// The list of macOS does not show what was asked for.
    case unconfirmed
  }

  private struct Hold {
    let ids: [Assertion.Kind: UInt32]
    let end: End
    let deadline: TimeInterval?
  }

  private static let name = "Naplater"
  /// Differences between both clocks that are not worth a new request.
  private static let tolerance: TimeInterval = 1

  package private(set) var state = State.off
  package var changed: () -> Void = {}
  private var wanted: End?
  private var held: Hold?
  /// What was let go of and has to be gone from the list.
  private var released: Set<UInt32> = []
  private let assertions: any Assertions
  private let clock: any Clock

  package var scope: Scope {
    didSet { if scope != oldValue { settle() } }
  }

  package init(assertions: any Assertions, clock: any Clock, scope: Scope) {
    self.assertions = assertions
    self.clock = clock
    self.scope = scope
  }

  package var timeLeft: TimeInterval? {
    guard case .awake(let end) = state else { return nil }
    return end.timeLeft(at: clock.now)
  }

  package var endDate: Date? {
    guard case .awake(let end) = state else { return nil }
    return end.date(at: clock.now)
  }

  package func turnOn(_ length: Length) {
    wanted = length.end(from: clock.now)
    settle()
  }

  package func turnOff() {
    wanted = nil
    settle()
  }

  /// Brings macOS in line with what is wanted, and reads back what became of it. Called whenever something changed.
  package func settle() {
    let now = clock.now
    if let left = wanted?.timeLeft(at: now), left <= 0 { wanted = nil }
    if let wanted {
      if !isHeld(until: wanted, at: now) { hold(until: wanted, at: now) }
    } else {
      release(held)
      held = nil
    }
    clock.call(after: wanted?.timeLeft(at: now)) { [weak self] in self?.settle() }
    let next = readBack()
    let isChanged = next != state
    state = next
    if isChanged { changed() }
  }

  private func isHeld(until end: End, at now: Moment) -> Bool {
    guard let held, held.end == end, isListed(held) else { return false }
    guard let deadline = held.deadline, let left = end.timeLeft(at: now) else { return true }
    return abs(deadline - now.uptime - left) <= Self.tolerance
  }

  /// Asks for the new ones first and lets go of the old ones after, so that there is no moment without.
  private func hold(until end: End, at now: Moment) {
    let left = end.timeLeft(at: now)
    var ids: [Assertion.Kind: UInt32] = [:]
    for kind in scope.kinds {
      ids[kind] = try? assertions.hold(kind, name: Self.name, limit: left)
    }
    let old = held
    held = Hold(ids: ids, end: end, deadline: left.map { now.uptime + $0 })
    release(old)
  }

  private func release(_ hold: Hold?) {
    for id in hold?.ids.values ?? [:].values {
      assertions.release(id)
      released.insert(id)
    }
  }

  private func isListed(_ hold: Hold) -> Bool {
    guard Set(hold.ids.keys) == scope.kinds, let list = assertions.list() else { return false }
    return Set(list.map(\.id)).isSuperset(of: hold.ids.values)
  }

  private func readBack() -> State {
    guard let list = assertions.list() else { return held == nil ? .off : .unconfirmed }
    let listed = Set(list.map(\.id))
    released.formIntersection(listed)
    guard released.isEmpty else { return .unconfirmed }
    guard let held else { return .off }
    return isListed(held) ? .awake(held.end) : .unconfirmed
  }
}
