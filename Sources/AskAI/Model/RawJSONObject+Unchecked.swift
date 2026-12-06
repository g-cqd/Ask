extension RawJSONObject {
    init(unchecked bytes: [UInt8]) {
        self.init(uncheckedValidObjectBytes: bytes)
    }
}
