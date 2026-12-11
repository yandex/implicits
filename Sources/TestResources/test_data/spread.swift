import Implicits

struct Flag {}

struct A {}
struct C {}

@Spreadable
struct Inner {
  @Given var c: C = C()
}

@Spreadable
struct Graph {
  @Given var a: A = A()
  @Given var flagValue: Flag = Flag()
  @Spread var inner: Inner = Inner()
}

// expected-error@+1 {{Spread of 'Dup' provides 'A' more than once}}
@Spreadable
struct Dup {
  @Given var a1: A = A()
  @Given var a2: A = A()
}

// expected-error@+1 {{Cyclic spread: Cyc1 -> Cyc2 -> Cyc1}}
@Spreadable
final class Cyc1 {
  @Given var a: A = A()
  @Spread var other: Cyc2
  init(o: Cyc2) { other = o }
}

// expected-error@+1 {{Cyclic spread: Cyc2 -> Cyc1 -> Cyc2}}
@Spreadable
final class Cyc2 {
  @Spread var back: Cyc1
  init(b: Cyc1) { back = b }
}

private func consumer(_: ImplicitScope) {
  @Implicit() var a: A
  @Implicit() var c: C
  @Implicit() var f: Flag
}

private func consumerOfGraph(_: ImplicitScope) {
  @Implicit() var g: Graph
}

private func ok(graph: Graph) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var g: Graph = graph
  consumer(scope)
}

private func spreadAndImplicit(graph: Graph) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread @Implicit() var g: Graph = graph
  consumer(scope)
  consumerOfGraph(scope)
}

private func spreadInsideImplicit(graph: Graph) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{'@Spread' must be outermost when combined with '@Implicit'}}
  @Implicit() @Spread var g: Graph = graph
}

private func noSpread(graph: Graph) {
  // expected-error@+1 {{Unresolved requirements: A, C, Flag}}
  let scope = ImplicitScope()
  defer { scope.end() }
  consumer(scope)
}

final class Holder {
  var graph = Graph()
}

// Type inference follows `@Implicit`.
private func inferredFromParameter(graph: Graph) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var g = graph
  consumer(scope)
}

private func inferredFromInit() {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var g = Graph()
  consumer(scope)
}

private func notInferable(holder: Holder) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{Unable to infer type, provide explicit type}}
  @Spread var g = holder.graph
}

// The later write wins: an explicit declaration after `@Spread` overrides it.
private func explicitAfterSpread(graph: Graph) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var g: Graph = graph
  @Implicit() var a = A()
  consumer(scope)
}

// Spread after an explicit line overwrites it: later write wins, no error.
private func explicitBeforeSpread(graph: Graph) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Implicit() var a = A()
  @Spread var g: Graph = graph
  consumer(scope)
}

private func twoExplicitAfterSpread(graph: Graph) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var g: Graph = graph
  // expected-note@+1 {{Previous declaration here}}
  @Implicit() var a1 = A()
  // expected-error@+1 {{Redeclaring implicit 'A' in the same scope}}
  @Implicit() var a2 = A()
}

// A spread between two explicit lines does not hide the duplicate.
private func explicitSpreadExplicit(graph: Graph) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-note@+1 {{Previous declaration here}}
  @Implicit() var a1 = A()
  @Spread var g: Graph = graph
  // expected-error@+1 {{Redeclaring implicit 'A' in the same scope}}
  @Implicit() var a2 = A()
}

// Two spreads sharing keys: the later one wins, no error.
private func twoSpreads(graph: Graph) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var g1: Graph = graph
  @Spread var g2: Graph = graph
  consumer(scope)
}

private func dup(d: Dup) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{Spread of 'Dup' provides 'A' more than once}}
  @Spread var x: Dup = d
}

private func cycle(c: Cyc1) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{Cyclic spread: Cyc1 -> Cyc2 -> Cyc1}}
  @Spread var x: Cyc1 = c
}

private func inherited(graph: Graph, _ scope: ImplicitScope) {
  // expected-error@+1 {{Writing to implicit scope without local 'ImplicitScope'}}
  @Spread var g: Graph = graph
}

final class AppGraphLike {
  let graph: Graph
  init(graph: Graph) {
    self.graph = graph
    let scope = ImplicitScope()
    defer { scope.end() }
    @Spread var g = self.graph
    consumer(scope)
  }
}
