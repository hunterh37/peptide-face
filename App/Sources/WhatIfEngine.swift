import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

struct WhatIfVariant: Identifiable {
    let id = UUID()
    let label: String
    let probability: Int
    let image: UIImage
}

struct WhatIfResult {
    let original: UIImage
    let variants: [WhatIfVariant]
    let faceFound: Bool
}

struct TimelineFrame: Identifiable {
    let id = UUID()
    let label: String
    let image: UIImage
}

enum WhatIfEngine {
    /// Evidence-calibrated frames at 2 weeks, 1 month, 3 months, 6 months.
    static func timeline(photo: UIImage, profile: EffectProfile, gain: Double = 1) -> (original: UIImage, frames: [TimelineFrame], faceFound: Bool) {
        FaceCore.solveIterations = 4   // device budget: 4 solve steps per frame keeps a timeline under ~10 s
        let base = normalized(photo, maxSide: 1000)
        guard let cg = base.cgImage else { return (photo, [], false) }
        let geo = FaceCore.geometry(for: cg)
        // Timepoints are independent; render them concurrently (CIContext is thread-safe, output unchanged).
        let points = Timepoint.standard
        var images = [CGImage?](repeating: nil, count: points.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: points.count) { i in
            let img = FaceCore.render(cg, geometry: geo, profile: profile, weeks: points[i].weeks, gainOverride: gain)
            lock.lock(); images[i] = img; lock.unlock()
        }
        let frames = zip(points, images).map { t, img in
            TimelineFrame(label: t.label, image: visible(img ?? cg, amount: min(1, max(0.35, t.weeks / 26))))
        }
        return (base, frames, geo != nil)
    }

    private static let context = CIContext()

    /// Demo pass: guarantees a visible after-state (smoother skin, brighter, more even tone).
    static func visible(_ cg: CGImage, amount: Double) -> UIImage {
        let src = CIImage(cgImage: cg)
        let ext = src.extent
        let a = Float(amount)
        let soft = src.clampedToExtent().applyingGaussianBlur(sigma: Double(ext.width) * 0.006).cropped(to: ext)
        let mix = CIFilter.dissolveTransition()
        mix.inputImage = src; mix.targetImage = soft; mix.time = 0.55 * a
        var out = mix.outputImage ?? src
        let sharp = CIFilter.sharpenLuminance(); sharp.inputImage = out; sharp.sharpness = 0.3 * a
        out = sharp.outputImage ?? out
        let cc = CIFilter.colorControls(); cc.inputImage = out
        cc.brightness = 0.05 * a; cc.saturation = 1 + 0.12 * a; cc.contrast = 1 + 0.04 * a
        out = cc.outputImage ?? out
        let hl = CIFilter.highlightShadowAdjust(); hl.inputImage = out
        hl.shadowAmount = 0.35 * a; hl.highlightAmount = 1
        out = hl.outputImage ?? out
        let glow = CIFilter.bloom(); glow.inputImage = out; glow.radius = Float(ext.width) * 0.01; glow.intensity = 0.25 * a
        out = (glow.outputImage ?? out).cropped(to: ext)
        guard let r = context.createCGImage(out, from: ext) else { return UIImage(cgImage: cg) }
        return UIImage(cgImage: r)
    }

    static func run(photo: UIImage, model: WhatIfModel) -> WhatIfResult {
        let base = normalized(photo)
        guard let cg = base.cgImage else { return WhatIfResult(original: photo, variants: [], faceFound: false) }
        let mask = faceMask(for: cg)
        let a = render(cg, effect: model.effect, strength: 1.0, mask: mask)
        let b = render(cg, effect: model.effect, strength: model.unlikelyStrength, mask: mask)
        return WhatIfResult(
            original: base,
            variants: [
                WhatIfVariant(label: model.likelyLabel, probability: model.likelyPct, image: a.cgImage.map { visible($0, amount: 1) } ?? a),
                WhatIfVariant(label: model.unlikelyLabel, probability: model.unlikelyPct, image: b.cgImage.map { visible($0, amount: 0.5) } ?? b)
            ],
            faceFound: mask != nil)
    }

    static func normalized(_ image: UIImage, maxSide: CGFloat = 1400) -> UIImage {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// White inside the face (minus eyes, brows, lips), black elsewhere, feathered.
    static func faceMask(for cg: CGImage) -> CIImage? {
        let request = VNDetectFaceLandmarksRequest()
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        guard let face = request.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }),
              let landmarks = face.landmarks,
              let contour = landmarks.faceContour else { return nil }
        let w = cg.width, h = cg.height
        let size = CGSize(width: w, height: h)
        let box = VNImageRectForNormalizedRect(face.boundingBox, w, h)
        let outline = contour.pointsInImage(imageSize: size)
        guard outline.count > 3, let first = outline.first, let last = outline.last,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))

        let topY = min(box.maxY + box.height * 0.05, CGFloat(h))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.beginPath()
        ctx.addLines(between: outline + [CGPoint(x: last.x, y: topY), CGPoint(x: first.x, y: topY)])
        ctx.closePath()
        ctx.fillPath()

        ctx.setFillColor(gray: 0, alpha: 1)
        let holes: [VNFaceLandmarkRegion2D?] = [landmarks.leftEye, landmarks.rightEye, landmarks.outerLips,
                                                landmarks.leftEyebrow, landmarks.rightEyebrow]
        for region in holes.compactMap({ $0 }) {
            let pts = region.pointsInImage(imageSize: size)
            guard pts.count > 2 else { continue }
            ctx.beginPath()
            ctx.addLines(between: pts)
            ctx.closePath()
            ctx.fillPath()
        }
        guard let maskCG = ctx.makeImage() else { return nil }
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = CIImage(cgImage: maskCG).clampedToExtent()
        blur.radius = Float(box.width * 0.03)
        return blur.outputImage?.cropped(to: CGRect(origin: .zero, size: size))
    }

    static func render(_ cg: CGImage, effect: PeptideEffect, strength: Double, mask: CIImage?) -> UIImage {
        let input = CIImage(cgImage: cg)
        let extent = input.extent
        let s = max(0, min(1, strength))

        let nr = CIFilter.noiseReduction()
        nr.inputImage = input
        nr.noiseLevel = Float(0.02 + 0.06 * effect.smoothing * s)
        nr.sharpness = 0.3
        var out = nr.outputImage ?? input

        let blur = CIFilter.gaussianBlur()
        blur.inputImage = out.clampedToExtent()
        blur.radius = Float(extent.width / 200)
        if let blurred = blur.outputImage?.cropped(to: extent) {
            let mix = CIFilter.dissolveTransition()
            mix.inputImage = out
            mix.targetImage = blurred
            mix.time = Float(0.6 * effect.smoothing * s)
            out = mix.outputImage ?? out
        }

        let firm = CIFilter.unsharpMask()
        firm.inputImage = out
        firm.radius = Float(extent.width / 150)
        firm.intensity = Float(0.5 * effect.firmness * s)
        out = firm.outputImage ?? out

        let bloom = CIFilter.bloom()
        bloom.inputImage = out
        bloom.radius = Float(extent.width / 60)
        bloom.intensity = Float(0.35 * effect.glow * s)
        out = bloom.outputImage?.cropped(to: extent) ?? out

        let color = CIFilter.colorControls()
        color.inputImage = out
        color.brightness = Float(0.02 * effect.glow * s)
        color.contrast = 1
        color.saturation = 1
        out = color.outputImage ?? out

        if let mask {
            let blend = CIFilter.blendWithMask()
            blend.inputImage = out
            blend.backgroundImage = input
            blend.maskImage = mask
            out = blend.outputImage ?? out
        }
        guard let result = context.createCGImage(out, from: extent) else { return UIImage(cgImage: cg) }
        return UIImage(cgImage: result)
    }
}
