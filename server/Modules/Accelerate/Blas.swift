public func cblas_scopy(
    _ count: Int32, _ from: UnsafePointer<Float>, _ fromStep: Int32, _ to: UnsafeMutablePointer<Float>, _ toStep: Int32
) {
    for k in 0 ..< Int(count) { to[k * Int(toStep)] = from[k * Int(fromStep)] }
}
