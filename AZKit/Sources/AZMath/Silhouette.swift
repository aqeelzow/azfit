import Foundation

/// A person's cut-out mask: 0 (background) to 255 (person), row by row from the top left.
public struct Silhouette: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public private(set) var pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height, "a mask has one byte for each pixel")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// Where the person is, in pixels: the box, and the middle of their weight in the picture.
    public struct Bounds: Sendable, Equatable {
        public var minX: Int
        public var minY: Int
        public var maxX: Int
        public var maxY: Int
        public var centerX: Double
        public var height: Int { maxY - minY + 1 }
    }

    public func bounds(threshold: UInt8 = 128) -> Bounds? {
        var box = Bounds(minX: width, minY: height, maxX: -1, maxY: -1, centerX: 0)
        var count = 0
        var sum = 0
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] >= threshold {
                box.minX = min(box.minX, x)
                box.maxX = max(box.maxX, x)
                box.minY = min(box.minY, y)
                box.maxY = y
                count += 1
                sum += x
            }
        }
        guard count > 0 else { return nil }
        box.centerX = Double(sum) / Double(count)
        return box
    }

    /// Pulls the soft edge in a little, so the room's colour doesn't show around the body.
    public func tightened() -> Silhouette {
        var result = self
        for i in pixels.indices { result.pixels[i] = UInt8(min(max((Int(pixels[i]) - 110) * 255 / 110, 0), 255)) }
        return result
    }

    /// Clears everything not joined to the biggest piece: a reflection in the mirror, a towel taken for a person.
    /// Soft edges of the biggest piece stay.
    public func keepingLargestRegion(threshold: UInt8 = 48) -> Silhouette {
        var labels = [Int32](repeating: 0, count: pixels.count)
        var sizes: [Int] = [0]
        var stack: [Int] = []
        for start in pixels.indices where pixels[start] >= threshold && labels[start] == 0 {
            let label = Int32(sizes.count)
            var size = 0
            labels[start] = label
            stack.append(start)
            while let i = stack.popLast() {
                size += 1
                let x = i % width
                if x > 0 { visit(i - 1) }
                if x < width - 1 { visit(i + 1) }
                if i >= width { visit(i - width) }
                if i < pixels.count - width { visit(i + width) }
            }
            sizes.append(size)

            func visit(_ i: Int) {
                guard pixels[i] >= threshold, labels[i] == 0 else { return }
                labels[i] = label
                stack.append(i)
            }
        }
        var result = self
        guard let largest = sizes.indices.dropFirst().max(by: { sizes[$0] < sizes[$1] }) else {
            result.pixels = [UInt8](repeating: 0, count: pixels.count)
            return result
        }
        for i in pixels.indices where labels[i] != Int32(largest) {
            let x = i % width
            let touches =
                labels[i] == 0
                && ((x > 0 && labels[i - 1] == Int32(largest)) || (x < width - 1 && labels[i + 1] == Int32(largest))
                    || (i >= width && labels[i - width] == Int32(largest))
                    || (i < pixels.count - width && labels[i + width] == Int32(largest)))
            if !touches { result.pixels[i] = 0 }
        }
        return result
    }
}

/// Puts every frame's person at the same height, standing on the same line, in the middle of the same canvas.
public enum ScanNormalizer {
    public struct Canvas: Sendable, Equatable {
        public var width: Double
        public var height: Double
        /// The body's height on the canvas, and where the feet stand, from the top.
        public var bodyHeight: Double
        public var floor: Double

        public init(width: Double, height: Double, bodyHeight: Double, floor: Double) {
            self.width = width
            self.height = height
            self.bodyHeight = bodyHeight
            self.floor = floor
        }

        public static let standard = Canvas(width: 720, height: 1200, bodyHeight: 1100, floor: 1150)
    }

    /// The body in one frame, as fractions of that frame's height.
    public struct Body: Sendable, Equatable {
        public var top: Double
        public var bottom: Double
        public var centerX: Double
        public var height: Double { bottom - top }

        public init(top: Double, bottom: Double, centerX: Double) {
            self.top = top
            self.bottom = bottom
            self.centerX = centerX
        }
    }

    /// Canvas point = frame point x `scale` + offset, with frame points as fractions of the frame's height.
    public struct Placement: Sendable, Equatable {
        public var scale: Double
        public var x: Double
        public var y: Double
    }

    /// Frames whose body is far from the usual height: a bad cut-out, or someone stepping out of the picture.
    public static func outliers(_ bodies: [Body]) -> Set<Int> {
        guard let usual = median(bodies.map(\.height)), usual > 0 else { return Set(bodies.indices) }
        return Set(bodies.indices.filter { abs(bodies[$0].height / usual - 1) > 0.12 })
    }

    /// Placements for a turn's frames in order. Each uses its neighbours' middle value, so one ragged cut-out doesn't
    /// make the model jump, while drifting towards the phone is still evened out.
    public static func placements(_ bodies: [Body], canvas: Canvas = .standard) -> [Placement] {
        let heights = smoothed(bodies.map(\.height))
        let centers = smoothed(bodies.map(\.centerX))
        let floors = smoothed(bodies.map(\.bottom))
        return bodies.indices.map { i in
            let scale = canvas.bodyHeight / max(heights[i], 0.01)
            return Placement(scale: scale, x: canvas.width / 2 - centers[i] * scale, y: canvas.floor - floors[i] * scale)
        }
    }

    /// The median of five, going round the turn.
    static func smoothed(_ values: [Double]) -> [Double] {
        guard values.count >= 5 else { return values }
        return values.indices.map { i in
            median((-2...2).map { values[(i + $0 + values.count) % values.count] }) ?? values[i]
        }
    }

    static func median(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.sorted()[values.count / 2]
    }
}
