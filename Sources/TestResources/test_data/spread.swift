import Implicits

struct Flag {}

struct A {}

@Spreadable
struct Provider {
  @Given var a: A = A()
  @Given var flagValue: Flag = Flag()
}

private func consumer(_: ImplicitScope) {
  @Implicit() var a: A
  @Implicit() var f: Flag
}

private func ok(provider: Provider) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var p: Provider = provider
  consumer(scope)
}

private func noSpread(provider: Provider) {
  // expected-error@+1 {{Unresolved requirements: A, Flag}}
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
