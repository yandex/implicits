// Copyright 2026 Yandex LLC. All rights reserved.

internal import Implicits
import Testing

@MainActor
struct SpreadMainActorSwift5Tests {
  @Test func `main actor provider spreads in Swift 5 mode`() {
    let scope = ImplicitScope()
    defer { scope.end() }
    @Spread var provider = Swift5MainActorProvider()
    #expect(readFlag(scope) == Swift5Flag(on: true))
  }
}

struct Swift5Flag: Equatable {
  var on: Bool
}

@Spreadable
@MainActor
final class Swift5MainActorProvider {
  @Given var flag: Swift5Flag
  init() { flag = Swift5Flag(on: true) }
}

@MainActor
private func readFlag(_: ImplicitScope) -> Swift5Flag {
  @Implicit() var flag: Swift5Flag
  return flag
}
