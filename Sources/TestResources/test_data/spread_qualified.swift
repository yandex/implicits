import Implicits

struct QualifiedLeaf {}

@Spreadable
struct QualifiedInner {
  @Implicits.Given var leaf: QualifiedLeaf = QualifiedLeaf()
}

@Spreadable
struct QualifiedOuter {
  @Implicits.Spread var inner: QualifiedInner = QualifiedInner()
}

private func useQualified() {
  let scope = ImplicitScope()
  defer { scope.end() }
  @Spread var outer = QualifiedOuter()
  @Implicit() var leaf: QualifiedLeaf
}
