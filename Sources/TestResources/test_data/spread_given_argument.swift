import Implicits

struct BadGivenTag {}

@Spreadable
struct BadGiven {
  // expected-error@+1 {{'@Given' argument must be a key path: '@Given(\.key)'}}
  @Given({ _ in ImplicitKey<Int, BadGivenTag>.self }) let value: Int = 7
}

private func unsupportedGivenIsNotATypeKey(g: BadGiven) {
  // expected-error@+1 {{Unresolved requirement: Int}}
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var provider: BadGiven = g
  @Implicit() var value: Int
}
