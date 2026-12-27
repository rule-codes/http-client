import Cardinal

extension Cardinal {
    init?(expected length: Int64) {
        guard let length = UInt(exactly: length) else { return nil }
        self.init(length)
    }
}
