import Implicits

@propertyWrapper
struct Spread<Value> {
  var wrappedValue: Value
}

private func localWrapper() {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var value: Int = 1
  _ = value
  _ = scope
}
