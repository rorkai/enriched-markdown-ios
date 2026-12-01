extension Equatable {
    /// Compares with a value whose type is only known at run time, as when
    /// comparing two existentials.
    func isEqual(to other: Any) -> Bool {
        self == other as? Self
    }
}
