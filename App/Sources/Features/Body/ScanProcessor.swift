import AZMath
import AZModel
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Turns a finished turn into a saved scan: cuts the person out of each picture, evens out their size and place, and
/// writes the cut-outs. The pictures with the room in them are never written to disk.
nonisolated enum ScanProcessor {
    enum Problem: Error { case noPerson, missedPart, unreadable }

    /// Finds the person in picture `index`. Samples pass their own.
    typealias Masker = @Sendable (CGImage, _ index: Int) throws -> Silhouette

    private static let maskHeight = 960

    /// Runs on the caller's thread, one picture at a time to keep memory and heat down.
    static func process(
        _ shots: [ScanRecorder.Shot], takenAt: Date, conditions: BodyScan.Conditions, mask: Masker = personMask,
        progress: @Sendable (Double) -> Void
    ) throws -> BodyScan {
        let id = UUID()
        do {
            let folder = try ScanFiles.makePartialFolder(id)
            var masks: [Silhouette] = []
            var bodies: [ScanNormalizer.Body] = []
            var used: [ScanRecorder.Shot] = []
            for (index, shot) in shots.enumerated() {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let image = decode(shot.picture) else { throw Problem.unreadable }
                    let cut = try mask(image, index).keepingLargestRegion()
                    guard let box = cut.bounds(), box.height > cut.height / 4 else { return }
                    let tall = Double(cut.height)
                    masks.append(cut.tightened())
                    bodies.append(.init(top: Double(box.minY) / tall, bottom: Double(box.maxY + 1) / tall, centerX: box.centerX / tall))
                    used.append(shot)
                }
                progress(Double(index + 1) / Double(shots.count) * 0.7)
            }
            guard !used.isEmpty else { throw Problem.noPerson }
            let bad = ScanNormalizer.outliers(bodies)
            let good = used.indices.filter { !bad.contains($0) }
            guard ScanFrames.isComplete(good.map { used[$0].angle }) else { throw Problem.missedPart }

            let places = ScanNormalizer.placements(good.map { bodies[$0] })
            var frames: [BodyScan.Frame] = []
            for (number, i) in good.enumerated() {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let image = decode(used[i].picture), let cutOut = render(image, masks[i], places[number]),
                        let data = encode(cutOut)
                    else { throw Problem.unreadable }
                    let file = String(format: "%02d.heic", number)
                    try ScanFiles.write(data, to: folder.appending(path: file))
                    frames.append(.init(file: file, angle: used[i].angle))
                }
                progress(0.7 + Double(number + 1) / Double(good.count) * 0.3)
            }
            return BodyScan(
                id: id, takenAt: takenAt, conditions: conditions, frames: frames, keyFrames: ScanFrames.keyFrames(frames.map(\.angle)))
        } catch {
            ScanFiles.clearPartials()
            throw error
        }
    }

    // MARK: Cutting out

    /// Vision's most careful person mask.
    static func personMask(_ image: CGImage, index: Int) throws -> Silhouette {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
        guard let buffer = request.results?.first?.pixelBuffer else { throw Problem.noPerson }
        let width = maskHeight * image.width / image.height
        guard let mask = silhouette(buffer, width: width, height: maskHeight) else { throw Problem.unreadable }
        return mask
    }

    /// Copies a one-byte mask at the size asked for. Vision's mask covers the whole picture whatever its own shape is.
    static func silhouette(_ buffer: CVPixelBuffer, width: Int? = nil, height: Int? = nil) -> Silhouette? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let (rows, columns) = (CVPixelBufferGetHeight(buffer), CVPixelBufferGetWidth(buffer))
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var pixels = [UInt8](repeating: 0, count: rows * columns)
        pixels.withUnsafeMutableBytes { target in
            for row in 0..<rows {
                target.baseAddress?.advanced(by: row * columns).copyMemory(from: base.advanced(by: row * stride), byteCount: columns)
            }
        }
        let whole = Silhouette(width: columns, height: rows, pixels: pixels)
        guard let width, let height, width != columns || height != rows else { return whole }
        guard let image = gray(whole), let context = grayContext(width: width, height: height) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return silhouette(context)
    }

    /// A gray drawing as a mask.
    static func silhouette(_ context: CGContext) -> Silhouette? {
        guard let data = context.data else { return nil }
        let count = context.width * context.height
        return Silhouette(width: context.width, height: context.height, pixels: Array(UnsafeRawBufferPointer(start: data, count: count)))
    }

    static func grayContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue)
    }

    private static func gray(_ mask: Silhouette) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(mask.pixels) as CFData) else { return nil }
        return CGImage(
            width: mask.width, height: mask.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: mask.width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: Drawing

    private static func render(_ image: CGImage, _ mask: Silhouette, _ place: ScanNormalizer.Placement) -> CGImage? {
        let canvas = ScanNormalizer.Canvas.standard
        guard let maskImage = gray(mask), let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // Core Graphics counts up from the bottom.
        let rect = CGRect(
            x: place.x, y: canvas.height - place.y - place.scale, width: place.scale * Double(image.width) / Double(image.height),
            height: place.scale)
        context.interpolationQuality = .high
        context.clip(to: rect, mask: maskImage)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    private static func decode(_ data: Data) -> CGImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    /// HEIC keeps the see-through background at a fraction of a PNG's size.
    private static func encode(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }
}
