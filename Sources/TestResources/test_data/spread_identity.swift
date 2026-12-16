import Implicits

// A generic provider is stored under its declaration, not the specialization.
// Two nested providers that share a short name stay separate.

struct SpreadLeafA {}
struct SpreadLeafB {}

@Spreadable
struct SpreadBox<T> {
  var value: T
  @Given var count: Int
}

struct SpreadOuterA {
  @Spreadable
  struct Inner {
    @Given var leaf: SpreadLeafA = SpreadLeafA()
  }
}

struct SpreadOuterB {
  @Spreadable
  struct Inner {
    @Given var leaf: SpreadLeafB = SpreadLeafB()
  }
}

private func boxWritten(box: SpreadBox<Int>) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var written: SpreadBox<Int> = box
  @Implicit() var count: Int
}

private func boxFromParameter(box: SpreadBox<Bool>) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var inferred = box
  @Implicit() var count: Int
}

private func boxFromInit() {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var inferred = SpreadBox(value: 1, count: 2)
  @Implicit() var count: Int
}

private func nestedOuterA() {
  // expected-error@+1 {{Unresolved requirement: SpreadLeafB}}
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var inner: SpreadOuterA.Inner = SpreadOuterA.Inner()
  @Implicit() var leaf: SpreadLeafA
  @Implicit() var other: SpreadLeafB
}

private func nestedOuterB(inner: SpreadOuterB.Inner) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var written: SpreadOuterB.Inner = inner
  @Implicit() var leaf: SpreadLeafB
}
