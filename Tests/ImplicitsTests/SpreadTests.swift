// Copyright 2026 Yandex LLC. All rights reserved.

@_spi(Unsafe) internal import Implicits
import Testing

@Suite(.serialized)
@MainActor
struct SpreadTests {
  @Test func `spread puts given fields, computed and nested ones into scope`() {
    let scope = ImplicitScope()
    defer { scope.end() }

    @Spread var owner = SpreadOwner(id: 7)

    #expect(get(\.id, scope) == 7)
    #expect(get(SpreadFlag.self, scope) == SpreadFlag(on: true))
    #expect(get(SpreadName.self, scope) == SpreadName(value: "n7"))
    #expect(get(\.launchID, scope) == 70)
  }

  @Test func `spread with implicit also puts the value itself`() {
    let scope = ImplicitScope()
    defer { scope.end() }

    @Spread @Implicit var owner = SpreadOwner(id: 3)

    #expect(get(SpreadOwner.self, scope) === owner)
    #expect(get(\.id, scope) == 3)
  }

  @Test func `later write wins between spread and explicit declaration`() {
    let scope = ImplicitScope()
    defer { scope.end() }

    @Implicit(\.id) var early = 1
    @Spread var owner = SpreadOwner(id: 2)
    #expect(get(\.id, scope) == 2)

    @Implicit(\.id) var late = 3
    #expect(get(\.id, scope) == 3)
  }

  @Test func `ending a nested scope restores values overwritten by spread`() {
    let scope = ImplicitScope()
    defer { scope.end() }
    @Implicit(\.id) var id = 1
    do {
      let scope = scope.nested()
      defer { scope.end() }
      @Spread var owner = SpreadOwner(id: 2)
      #expect(get(\.id, scope) == 2)
    }
    #expect(get(\.id, scope) == 1)
  }

  @Test func `spread member is a plain stored property`() {
    // No scope here: a property wrapper on the member would write and trap.
    let owner = SpreadOwner(id: 1)
    #expect(Mirror(reflecting: owner).children.map(\.label).contains("inner"))
    let _: SpreadInner = owner.inner
  }

  @Test func `main actor graph spreads through an isolated conformance`() {
    let scope = ImplicitScope()
    defer { scope.end() }

    @Spread var graph = SpreadMainActorGraph()

    #expect(get(SpreadFlag.self, scope) == SpreadFlag(on: false))
  }
}

struct SpreadFlag: Equatable {
  var on: Bool
}

struct SpreadName: Equatable {
  var value: String
}

@Spreadable
struct SpreadInner {
  @Given(\.launchID) var launch: Int
}

@Spreadable
final class SpreadOwner {
  @Given(\.id) let id: Int
  @Given var flag: SpreadFlag
  // `let` member: compiles only while the member `@Spread` is the marker macro.
  @Spread let inner: SpreadInner
  @Given var name: SpreadName {
    SpreadName(value: "n\(id)")
  }

  init(id: Int) {
    inner = SpreadInner(launch: id * 10)
    flag = SpreadFlag(on: id > 0)
    self.id = id
  }
}

@Spreadable
@MainActor
final class SpreadMainActorGraph {
  @Given var flag: SpreadFlag = .init(on: false)
}
