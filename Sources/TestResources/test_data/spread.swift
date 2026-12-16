import Implicits

struct Flag {}

struct A {}
struct C {}

@Spreadable
struct Inner {
  @Given var c: C = C()
}

@Spreadable
struct Provider {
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

private func ok(provider: Provider) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var p: Provider = provider
  consumer(scope)
}

private func noSpread(provider: Provider) {
  // expected-error@+1 {{Unresolved requirements: A, C, Flag}}
  let scope = ImplicitScope()
  defer { scope.end() }
  consumer(scope)
}

final class Holder {
  var provider = Provider()
}

// Type inference follows `@Implicit`.
private func inferredFromParameter(provider: Provider) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var p = provider
  consumer(scope)
}

private func inferredFromInit() {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var p = Provider()
  consumer(scope)
}

private func notInferable(holder: Holder) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-error@+1 {{Unable to infer type, provide explicit type}}
  @Spread var p = holder.provider
}

// The later write wins: an explicit declaration after `@Spread` overrides it.
private func explicitAfterSpread(provider: Provider) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var p: Provider = provider
  @Implicit() var a = A()
  consumer(scope)
}

// A spread between two explicit lines does not hide the duplicate.
private func explicitSpreadExplicit(provider: Provider) {
  let scope = ImplicitScope()
  defer { scope.end() }
  // expected-note@+1 {{Previous declaration here}}
  @Implicit() var a1 = A()
  @Spread var p: Provider = provider
  // expected-error@+1 {{Redeclaring implicit 'A' in the same scope}}
  @Implicit() var a2 = A()
}

// Two spreads sharing keys: the later one wins, no error.
private func twoSpreads(provider: Provider) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var p1: Provider = provider
  @Spread var p2: Provider = provider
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

private func inherited(provider: Provider, _ scope: ImplicitScope) {
  // expected-error@+1 {{Writing to implicit scope without local 'ImplicitScope'}}
  @Spread var p: Provider = provider
}

final class AppProviderLike {
  let provider: Provider
  init(provider: Provider) {
    self.provider = provider
    let scope = ImplicitScope()
    defer { scope.end() }
    @Spread var p = self.provider
    consumer(scope)
  }
}
