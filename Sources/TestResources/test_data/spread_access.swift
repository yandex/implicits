import Implicits

// The generated spread method must be as visible as the type.

package struct AccessPackageValue {}

@Spreadable
package struct AccessPackageGraph {
  @Given package var value: AccessPackageValue = AccessPackageValue()
}

public struct AccessPublicValue {}

public struct AccessOuter {}

public extension AccessOuter {
  @Spreadable
  struct Nested {
    @Given var value: AccessPublicValue = AccessPublicValue()
  }
}

private func useAccess(graph: AccessPackageGraph, nested: AccessOuter.Nested) {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var spreadGraph: AccessPackageGraph = graph
  @Spread var spreadNested: AccessOuter.Nested = nested
  @Implicit() var package: AccessPackageValue
  @Implicit() var value: AccessPublicValue
}
