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

  @Test func `outermost spread keeps the field when it shares the value type`() {
    let other = SpreadOrderNode()
    other.next = other
    let parent = SpreadOrderNode()
    parent.next = other
    let scope = ImplicitScope()
    defer { scope.end() }

    @Spread @Implicit var node = parent

    #expect(get(SpreadOrderNode.self, scope) === other)
    #expect(node === parent)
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

  @Test func `active conditional branches are spread`() {
    let scope = ImplicitScope()
    defer { scope.end() }
    @Spread var graph = SpreadConditional()
    #expect(get(Int.self, scope) == 7)
  }

  @Test func `elseif and else branches are spread`() {
    let scope = ImplicitScope()
    defer { scope.end() }
    @Spread var elseIf = SpreadElseIf()
    @Spread var otherwise = SpreadElse()
    #expect(get(SpreadElseIfValue.self, scope) == SpreadElseIfValue(n: 2))
    #expect(get(SpreadElseValue.self, scope) == SpreadElseValue(n: 3))
  }

  @Test func `given and spread on one getter read the value once`() {
    let scope = ImplicitScope()
    defer { scope.end() }
    let parent = SpreadCountedParent()
    @Spread var owner = parent
    #expect(get(SpreadCountedChild.self, scope).n == 1)
    #expect(get(Int.self, scope) == 1)
    #expect(parent.reads == 1)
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
final class SpreadOrderNode {
  var next: SpreadOrderNode?
  @Given var child: SpreadOrderNode { next! }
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

@Spreadable
struct SpreadConditional {
  #if true
  @Given let value: Int = 7
  #else
  @Given let value: String = "no"
  #endif
}

struct SpreadElseIfValue: Equatable {
  var n: Int
}

struct SpreadElseValue: Equatable {
  var n: Int
}

@Spreadable
struct SpreadElseIf {
  #if false
  @Given var value: SpreadElseIfValue = .init(n: 1)
  #elseif true
  @Given var value: SpreadElseIfValue = .init(n: 2)
  #else
  @Given var value: SpreadElseIfValue = .init(n: 3)
  #endif
}

@Spreadable
struct SpreadElse {
  #if false
  @Given var value: SpreadElseValue = .init(n: 1)
  #elseif false
  @Given var value: SpreadElseValue = .init(n: 2)
  #else
  @Given var value: SpreadElseValue = .init(n: 3)
  #endif
}

@Spreadable
struct SpreadCountedChild {
  @Given var n: Int
}

@Spreadable
final class SpreadCountedParent {
  var reads = 0
  @Given @Spread var child: SpreadCountedChild {
    reads += 1
    return SpreadCountedChild(n: reads)
  }
}
