import Cardinal

extension Cardinal {
    init?(expected length: Int64) {
        guard length >= 0 else { return nil }
        self.init(UInt(length))
    }
}
