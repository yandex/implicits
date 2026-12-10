import Implicits

// The owner type lives in another module: keys come from its interface.

private func crossConsumer(_: ImplicitScope) {
  @Implicit() var a: CrossA
  @Implicit() var b: CrossB
  @Implicit(\.crossFlag) var flag
}

private func crossSpread(owner: CrossOwnerGraph) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var g = owner
  crossConsumer(scope)
}

private func crossNoSpread(owner: CrossOwnerGraph) {
  // expected-error@+1 {{Unresolved requirements: CrossA, CrossB, \.crossFlag}}
  let scope = ImplicitScope()
  defer { scope.end() }
  crossConsumer(scope)
}
