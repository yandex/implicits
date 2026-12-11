import Implicits

@propertyWrapper
struct OrderWrapper<Value>: _ImplicitSpreadable {
  var wrappedValue: Value

  func _implicitSpread(_: _ImplicitSpreadWriter) {}
}

struct OrderFlag {}

@Spreadable
struct OrderLeaf {
  @Given var value: Int = 1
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
struct OrderHost {
  @Given @OrderWrapper var innerGiven: Int = 1
}

@Spreadable
struct OrderBadGiven {
  // expected-error@+1 {{'@Given' must be outermost}}
  @OrderWrapper @Given var wrappedGiven: OrderFlag = OrderFlag()
}

@Spreadable
struct OrderBadSpread {
  // expected-error@+1 {{'@Spread' must be outermost}}
  @OrderWrapper @Spread var wrappedSpread: OrderLeaf = OrderLeaf()
}

@Spreadable
struct OrderSplit {
  // expected-error@+1 {{'@Given' must be outermost}}
  @Spread @OrderWrapper @Given var split: OrderLeaf = OrderLeaf()
}

private func readsInnerGiven(source: OrderHost) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var host = source
  @Implicit() var innerGiven: Int
  _ = host
}

private func spreadAboveImplicit(source: OrderLeaf) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread @Implicit var node = source
  @Implicit() var value: Int
  _ = node
}

private func implicitBelowAnotherWrapper(source: OrderLeaf) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{'@Implicit' property wrapper must be outermost}}
  @Spread @OrderWrapper @Implicit var node: OrderLeaf = source
  _ = node
}

private func spreadBelowWrapper(source: OrderLeaf) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{'@Spread' must be outermost}}
  @OrderWrapper @Spread var node: OrderLeaf = source
  _ = node
}
