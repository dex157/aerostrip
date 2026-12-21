import AppKit
import CoreText
import ObjectiveC
import QuartzCore
import ScreenCaptureKit
import StripCore
import simd

extension StripProjection {
    init(_ transform: CATransform3D) {
        self.init(simd_double3x3(columns: (
            .init(transform.m11, transform.m12, transform.m14),
            .init(transform.m21, transform.m22, transform.m24),
            .init(transform.m41, transform.m42, transform.m44)
        )))
    }

    var caTransform3D: CATransform3D {
        var t = CATransform3DIdentity
        (t.m11, t.m12, t.m14) = (matrix[0].x, matrix[0].y, matrix[0].z)
        (t.m21, t.m22, t.m24) = (matrix[1].x, matrix[1].y, matrix[1].z)
        (t.m41, t.m42, t.m44) = (matrix[2].x, matrix[2].y, matrix[2].z)
        return t
    }
}

extension PerspectiveHomography {
    var caTransform3D: CATransform3D {
        let m = matrixComponents()
        var t = CATransform3DIdentity
        t.m11 = m.m11; t.m21 = m.m21; t.m41 = m.m41
        t.m12 = m.m12; t.m22 = m.m22; t.m42 = m.m42
        t.m14 = m.m14; t.m24 = m.m24; t.m44 = 1
        return t
    }
}
