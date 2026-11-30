import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins

/// Visible 3D-texture layer on top of the FaceCore frame, driven by the peptide's measured effects.
/// smooth: wrinkles + texture, glow: hydration, even: tone + elasticity. Each 0...1.5.
enum Face3DSkin {
    struct Amount: Equatable { var smooth = 0.0, glow = 0.0, even = 0.0 }

    static func amount(_ p: EffectProfile, weeks: Double, strength: Double) -> Amount {
        let f = p.progress(weeks: weeks) * strength
        func c(_ v: Double) -> Double { min(1.5, max(0, v)) }
        return Amount(smooth: c((p.wrinkle + p.texture) / 30 * f), glow: c(p.hydration / 15 * f),
                      even: c((p.evenness + p.elasticity) / 12 * f))
    }

    private static let ctx = CIContext(options: [.cacheIntermediates: false])

    static func apply(_ cg: CGImage, _ a: Amount) -> CGImage {
        guard a.smooth + a.glow + a.even > 0.01 else { return cg }
        let src = CIImage(cgImage: cg), ext = src.extent
        // Skin smoothing: damp fine detail (pores, fine lines) with a small-radius blur mix; features stay.
        let blur = src.clampedToExtent().applyingGaussianBlur(sigma: 0.9 + 0.7 * a.smooth).cropped(to: ext)
        var out = blur.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: src, kCIInputTimeKey: 1 - 0.45 * min(a.smooth, 1.2)])
        // Even tone: lift shadows (under-eye, nasolabial), slight desaturate of redness.
        out = out.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": 0.3 * a.even, "inputHighlightAmount": 1])
        // Glow: brighter, warmer, a touch more saturated.
        out = out.applyingFilter("CIColorControls", parameters: [
            kCIInputBrightnessKey: 0.02 * a.glow, kCIInputSaturationKey: 1 + 0.08 * a.glow - 0.04 * a.even])
            .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 6500 - 250 * a.glow, y: 0)])
        return ctx.createCGImage(out.cropped(to: ext), from: ext) ?? cg
    }
}
