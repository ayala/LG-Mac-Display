import Foundation

struct HuePoint: Codable, Sendable {
    let x: Double
    let y: Double

    private func distance(_ other: Self) -> Double { hypot(x - other.x, y - other.y) }

    func matches(_ other: Self) -> Bool { distance(other) < 0.02 }

    // Hue's wide RGB D65 conversion keeps chromaticity separate from dimming.
    init(rgb: Int) {
        func linear(_ byte: Int) -> Double {
            let value = Double(byte & 255) / 255
            return value > 0.04045 ? pow((value + 0.055) / 1.055, 2.4) : value / 12.92
        }
        let r = linear(rgb >> 16), g = linear(rgb >> 8), b = linear(rgb)
        let X = 0.664511*r + 0.154324*g + 0.162028*b
        let Y = 0.283881*r + 0.668433*g + 0.047685*b
        let Z = 0.000088*r + 0.072310*g + 0.986039*b
        let sum = max(X + Y + Z, 0.000001)
        x = X / sum
        y = Y / sum
    }

    init(x: Double, y: Double) { self.x = x; self.y = y }

    var rgb: Int {
        let X = x / max(y, 0.000001), Z = (1 - x - y) / max(y, 0.000001)
        let r = 1.656492*X - 0.354851 - 0.255038*Z
        let g = -0.707196*X + 1.655397 + 0.036152*Z
        let b = 0.051713*X - 0.121364 + 1.011530*Z
        let scale = max(r, g, b, 1)
        func byte(_ channel: Double) -> Int {
            let value = max(0, channel / scale)
            let gamma = value <= 0.0031308 ? 12.92*value : 1.055*pow(value, 1/2.4) - 0.055
            return Int((255 * gamma).rounded())
        }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    struct Gamut: Decodable {
        let red, green, blue: HuePoint
    }

    func clipped(to gamut: Gamut?) -> Self {
        guard let gamut else { return self }
        let edges = [(gamut.red, gamut.green), (gamut.green, gamut.blue), (gamut.blue, gamut.red)]
        let sides = edges.map { a, b in (x-a.x)*(b.y-a.y) - (y-a.y)*(b.x-a.x) }
        if sides.allSatisfy({ $0 >= 0 }) || sides.allSatisfy({ $0 <= 0 }) { return self }
        let points = edges.map { a, b in
            let dx = b.x-a.x, dy = b.y-a.y
            let t = min(1, max(0, ((x-a.x)*dx + (y-a.y)*dy) / max(0.000001, dx*dx + dy*dy)))
            return HuePoint(x: a.x + t*dx, y: a.y + t*dy)
        }
        return points.min { distance($0) < distance($1) } ?? self
    }
}
