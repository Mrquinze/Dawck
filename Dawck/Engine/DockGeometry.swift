import CoreGraphics

/// Edge-relative geometry for one dock.
///
/// Everything is described on two axes so one piece of maths serves all four
/// edges: the *main* axis runs along the dock and the *cross* axis runs away
/// from the screen edge it is pinned to. `point(m:c:)` is the one place that
/// turns that into view coordinates (origin bottom-left).
///
/// The window is larger than the visible plate: it carries room for the
/// shadow and glow, and for tiles to grow past the plate when magnified.
struct DockMetrics: Equatable {
    var edge: DockEdge
    var count: Int
    /// The tile size across the dock.
    var tile: CGFloat
    var maxTile: CGFloat
    var gap: CGFloat
    var padding: CGFloat
    var indicatorGutter: CGFloat
    var labelGutter: CGFloat
    var shadowMargin: CGFloat
    var liftAllowance: CGFloat
    var minPlateLength: CGFloat
    var stretchLength: CGFloat?
    /// The resting row: tile widths plus the gaps between them.
    var restRowLength: CGFloat

    var isHorizontal: Bool { edge.isHorizontal }

    var plateLength: CGFloat { max(restRowLength + 2 * padding, minPlateLength, stretchLength ?? 0) }
    var plateBreadth: CGFloat { padding + indicatorGutter + labelGutter + tile + padding }

    var openOverflow: CGFloat { max(maxTile - tile, 0) + liftAllowance }
    /// Room past each end of the plate for the plate itself to stretch into
    /// while magnified tiles push the row apart.
    var endOverflow: CGFloat { max(maxTile - tile, 0) * 1.15 + tile * 0.1 }

    var windowLength: CGFloat { plateLength + 2 * endOverflow + 2 * shadowMargin }
    var windowBreadth: CGFloat { plateBreadth + openOverflow + 2 * shadowMargin }

    var windowSize: CGSize {
        isHorizontal ? CGSize(width: windowLength, height: windowBreadth) : CGSize(width: windowBreadth, height: windowLength)
    }

    var plateRect: CGRect {
        switch edge {
        case .bottom:
            return CGRect(x: shadowMargin + endOverflow, y: shadowMargin, width: plateLength, height: plateBreadth)
        case .top:
            return CGRect(x: shadowMargin + endOverflow, y: windowBreadth - shadowMargin - plateBreadth, width: plateLength, height: plateBreadth)
        case .left:
            return CGRect(x: shadowMargin, y: shadowMargin + endOverflow, width: plateBreadth, height: plateLength)
        case .right:
            return CGRect(x: windowBreadth - shadowMargin - plateBreadth, y: shadowMargin + endOverflow, width: plateBreadth, height: plateLength)
        }
    }

    func point(m: CGFloat, c: CGFloat) -> CGPoint {
        let plate = plateRect
        switch edge {
        case .bottom: return CGPoint(x: plate.minX + m, y: plate.minY + c)
        case .top: return CGPoint(x: plate.minX + m, y: plate.maxY - c)
        case .left: return CGPoint(x: plate.minX + c, y: plate.maxY - m)
        case .right: return CGPoint(x: plate.maxX - c, y: plate.maxY - m)
        }
    }

    func mainCoordinate(of p: CGPoint) -> CGFloat {
        let plate = plateRect
        return isHorizontal ? p.x - plate.minX : plate.maxY - p.y
    }

    func crossCoordinate(of p: CGPoint) -> CGFloat {
        let plate = plateRect
        switch edge {
        case .bottom: return p.y - plate.minY
        case .top: return plate.maxY - p.y
        case .left: return p.x - plate.minX
        case .right: return plate.maxX - p.x
        }
    }

    var iconBase: CGFloat { padding + indicatorGutter + labelGutter }

    var tileAnchor: CGPoint {
        switch edge {
        case .bottom: return CGPoint(x: 0.5, y: 0)
        case .top: return CGPoint(x: 0.5, y: 1)
        case .left: return CGPoint(x: 0, y: 0.5)
        case .right: return CGPoint(x: 1, y: 0.5)
        }
    }

    var inward: CGVector {
        switch edge {
        case .bottom: return CGVector(dx: 0, dy: 1)
        case .top: return CGVector(dx: 0, dy: -1)
        case .left: return CGVector(dx: 1, dy: 0)
        case .right: return CGVector(dx: -1, dy: 0)
        }
    }

    /// A tile's size on screen for a main-axis width, at rest.
    func tileSize(mainLength: CGFloat) -> CGSize {
        isHorizontal ? CGSize(width: mainLength, height: tile) : CGSize(width: tile, height: mainLength)
    }
}

/// Where each tile sits and how large it is, for a given pointer position —
/// a pure function, so the maths is testable and animation is just "feed it a
/// number that changes over time".
///
/// It follows the real Dock: tiles near the pointer grow along a smooth bump,
/// neighbours slide apart, and the row is anchored so the tile under the
/// pointer stays under it as you move.
enum DockLayout {
    struct Input {
        var widths: [CGFloat]
        var magnifies: [Bool]
        var base: CGFloat
        var maxSize: CGFloat
        var gap: CGFloat
        var padding: CGFloat
        var pointer: CGFloat?
        var strength: CGFloat
        var spread: CGFloat = 2.4
        var gapIndex: Int?
        var gapWidth: CGFloat = 0
        var endSlack: CGFloat = 0
        var plateLength: CGFloat = 0
    }

    struct Tile: Equatable {
        var center: CGFloat
        var scale: CGFloat
        var proximity: CGFloat
        var width: CGFloat
    }

    /// 1 at the pointer, falling smoothly to 0 with zero slope at both ends.
    static func falloff(distance: CGFloat, radius: CGFloat) -> CGFloat {
        guard radius > 0, distance < radius else { return 0 }
        let t = distance / radius
        let v = 1 - t * t
        return v * v
    }

    static func restCenters(_ input: Input) -> [CGFloat] {
        var centers: [CGFloat] = []
        var cursor = input.padding
        for (index, width) in input.widths.enumerated() {
            if input.gapIndex == index { cursor += input.gapWidth + input.gap }
            centers.append(cursor + width / 2)
            cursor += width + input.gap
        }
        return centers
    }

    static func compute(_ input: Input) -> [Tile] {
        let count = input.widths.count
        guard count > 0 else { return [] }
        let rest = restCenters(input)
        let ratio = input.base > 0 ? max(input.maxSize / input.base, 1) : 1
        let radius = input.spread * input.base
        let active = input.pointer != nil && input.strength > 0.0001

        var scales = [CGFloat](repeating: 1, count: count)
        var proximity = [CGFloat](repeating: 0, count: count)
        if active, let pointer = input.pointer {
            for index in 0..<count {
                // Wide tiles measure from their nearest edge, not their middle.
                let half = max(0, input.widths[index] - input.base) / 2
                let distance = max(0, abs(pointer - rest[index]) - half)
                let f = falloff(distance: distance, radius: radius)
                proximity[index] = f * input.strength
                if input.magnifies[index] { scales[index] = 1 + (ratio - 1) * f * input.strength }
            }
        }

        var lefts = [CGFloat](repeating: 0, count: count)
        var cursor = input.padding
        for index in 0..<count {
            if input.gapIndex == index { cursor += input.gapWidth + input.gap }
            lefts[index] = cursor
            cursor += input.widths[index] * scales[index] + input.gap
        }

        var shift: CGFloat = 0
        if active, let pointer = input.pointer {
            var index = 0
            while index < count - 1 && pointer > rest[index] + input.widths[index] / 2 + input.gap / 2 { index += 1 }
            let restLeft = rest[index] - input.widths[index] / 2
            let fraction = input.widths[index] > 0 ? min(max((pointer - restLeft) / input.widths[index], 0), 1) : 0.5
            let mapped = lefts[index] + fraction * input.widths[index] * scales[index]
            shift = (pointer - mapped) * input.strength
            let first = lefts[0] + shift
            let last = lefts[count - 1] + input.widths[count - 1] * scales[count - 1] + shift
            if first < -input.endSlack { shift += -input.endSlack - first }
            if last > input.plateLength + input.endSlack { shift -= last - (input.plateLength + input.endSlack) }
        }

        return (0..<count).map { index in
            let width = input.widths[index] * scales[index]
            return Tile(center: lefts[index] + shift + width / 2, scale: scales[index], proximity: proximity[index], width: input.widths[index])
        }
    }

    static func insertionIndex(at pointer: CGFloat, tiles: [Tile]) -> Int {
        for (index, tile) in tiles.enumerated() where pointer < tile.center { return index }
        return tiles.count
    }

    static func hitIndex(at pointer: CGFloat, tiles: [Tile]) -> Int? {
        for (index, tile) in tiles.enumerated() {
            let half = tile.width * tile.scale / 2
            if pointer >= tile.center - half && pointer <= tile.center + half { return index }
        }
        return nil
    }
}
