import Implicits

struct GivenValue {}

private func read(_: ImplicitScope) {
  @Implicit() var value: GivenValue
}

private func declareAndRead() {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Given var value = GivenValue()
  read(scope)
}

private func duplicate() {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-note@+1 {{Previous declaration here}}
  @Implicit var first = GivenValue()
  // expected-error@+1 {{Redeclaring implicit 'GivenValue' in the same scope}}
  @Given var second = GivenValue()
}

private func noScope(_: ImplicitScope) {
  // expected-error@+1 {{Writing to implicit scope without local 'ImplicitScope'}}
  @Given var value = GivenValue()
}

@propertyWrapper
struct GivenWrapper<Value> {
  var wrappedValue: Value
}

private func givenBelowWrapper() {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{'@Given' must be outermost}}
  @GivenWrapper @Given var value = GivenValue()
}

private func givenBelowImplicit() {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{'@Given' must be outermost}}
  @Implicit @Given var value = GivenValue()
}
