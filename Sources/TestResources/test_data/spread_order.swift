import Implicits

@propertyWrapper
struct OrderWrapper<Value> {
  var wrappedValue: Value
}

// `@MainActor` is not a property wrapper, so it may sit on either side.
@MainActor
@Spreadable
final class MainActorAbove {
  @Given var value: Int = 1
}

@Spreadable
@MainActor
final class MainActorBelow {
  @Given var value: Int = 2
}

@Spreadable
struct OrderLeaf {
  @Given var value: Int = 1
}

private func spreadBelowImplicit(source: OrderLeaf) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{'@Spread' must be outermost}}
  @Implicit @Spread var node = source
  _ = node
}

@Spreadable
struct OrderBadGiven {
  // expected-error@+1 {{'@Given' must be outermost}}
  @OrderWrapper @Given var wrappedGiven: Int = 1
}

private func spreadBelowWrapper(source: OrderLeaf) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{'@Spread' must be outermost}}
  @OrderWrapper @Spread var node: OrderLeaf = source
  _ = node
}

@Spreadable
struct OrderBadSpread {
  // expected-error@+1 {{'@Spread' must be outermost}}
  @OrderWrapper @Spread var wrappedSpread: OrderLeaf = OrderLeaf()
}
