// Copyright 2026 Yandex LLC. All rights reserved.

@_spi(Unsafe) internal import Implicits
import Testing

@Suite(.serialized)
@MainActor
struct SpreadTests {
  @Test func `spread puts given fields, computed ones too, into scope`() {
    let scope = ImplicitScope()
    defer { scope.end() }

    @Spread var owner = SpreadOwner(id: 7)

    #expect(get(\.id, scope) == 7)
    #expect(get(SpreadFlag.self, scope) == SpreadFlag(on: true))
    #expect(get(SpreadName.self, scope) == SpreadName(value: "n7"))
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

  @Test func `active conditional branches are spread`() {
    let scope = ImplicitScope()
    defer { scope.end() }
    @Spread var conditional = SpreadConditional()
    #expect(get(Int.self, scope) == 2)
    #expect(get(SpreadName.self, scope) == SpreadName(value: "else"))
  }

  @Test func `main actor provider spreads through an isolated conformance`() {
    let scope = ImplicitScope()
    defer { scope.end() }

    @Spread var provider = SpreadMainActorProvider()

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
final class SpreadOwner {
  @Given(\.id) let id: Int
  @Given var flag: SpreadFlag
  @Given var name: SpreadName {
    SpreadName(value: "n\(id)")
  }

  init(id: Int) {
    flag = SpreadFlag(on: id > 0)
    self.id = id
  }
}

@Spreadable
@MainActor
final class SpreadMainActorProvider {
  @Given var flag: SpreadFlag = .init(on: false)
}

@Spreadable
struct SpreadConditional {
  #if false
  @Given var value: Int = 1
  #elseif true
  @Given var value: Int = 2
  #else
  @Given var value: Int = 3
  #endif

  #if false
  @Given var name: SpreadName = .init(value: "if")
  #else
  @Given var name: SpreadName = .init(value: "else")
  #endif
}
