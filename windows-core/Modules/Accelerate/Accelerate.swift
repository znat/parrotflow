// The three calls the parser makes, with Apple's signatures.
public typealias vDSP_Length = UInt
public typealias vDSP_Stride = Int

public func vDSP_mmul(
    _ a: UnsafePointer<Float>, _: vDSP_Stride, _ b: UnsafePointer<Float>, _: vDSP_Stride,
    _ c: UnsafeMutablePointer<Float>, _: vDSP_Stride, _ rows: vDSP_Length, _ columns: vDSP_Length, _ inner: vDSP_Length
) {
    let rows = Int(rows), columns = Int(columns), inner = Int(inner)
    for row in 0 ..< rows {
        let out = c + row * columns
        for column in 0 ..< columns { out[column] = 0 }
        for k in 0 ..< inner {
            let scale = a[row * inner + k], from = b + k * columns
            for column in 0 ..< columns { out[column] += scale * from[column] }
        }
    }
}

public func vDSP_mtrans(
    _ a: UnsafePointer<Float>, _: vDSP_Stride, _ c: UnsafeMutablePointer<Float>, _: vDSP_Stride,
    _ rows: vDSP_Length, _ columns: vDSP_Length
) {
    let rows = Int(rows), columns = Int(columns)
    for row in 0 ..< rows {
        for column in 0 ..< columns { c[row * columns + column] = a[column * rows + row] }
    }
}

public func vDSP_maxviD(
    _ a: UnsafePointer<Double>, _: vDSP_Stride, _ top: UnsafeMutablePointer<Double>,
    _ at: UnsafeMutablePointer<vDSP_Length>, _ count: vDSP_Length
) {
    top.pointee = -.infinity
    at.pointee = 0
    for k in 0 ..< Int(count) where a[k] > top.pointee {
        top.pointee = a[k]
        at.pointee = vDSP_Length(k)
    }
}
