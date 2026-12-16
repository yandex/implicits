// Copyright 2026 Yandex LLC. All rights reserved.

@_spi(Unsafe) internal import Implicits
import Testing

struct GivenTests {
  @Test func `local given puts the value into scope`() {
    let scope = ImplicitScope()
    defer { scope.end() }

    @Given(\.id) var id = 1
    @Given var name = "name"

    #expect(get(\.id, scope) == 1)
    #expect(get(String.self, scope) == "name")
  }
}
