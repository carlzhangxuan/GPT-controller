import ControllerCore
import SwiftUI

// The catalog is local. No device identifier is included in a PlayStation URL.
// Color codes are based on the community table, not on light-bar settings.
// https://github.com/dualshock-tools/dualshock-tools.github.io/blob/main/js/controllers/ds5-controller.js
struct PadColor: Decodable, Identifiable, Equatable {
    enum Edition: String, Decodable { case regular, special, edge }
    let edition: Edition
    let code: String?
    let name: String
    let rgb: String
    let page: URL
    let image: URL
    var id: String { edition.rawValue + "-" + name }
    var edge: Bool { edition == .edge }
    var paint: SIMD4<Float> {
        let number = UInt32(rgb, radix: 16) ?? 0xDDDDDD
        var finish: Float = 0
        switch code {
        case "06": finish = 3
        case "10", "11", "12": finish = 1
        case "13", "14", "15": finish = 2
        default: break
        }
        return SIMD4(
            Float(number >> 16) / 255, Float(number >> 8 & 255) / 255, Float(number & 255) / 255, finish)
    }
    var swatch: Color {
        Color(red: Double(paint.x), green: Double(paint.y), blue: Double(paint.z))
    }
    static var catalog: [PadColor] = {
        guard let url = PadResources.url("Colors.json"), let data = try? Data(contentsOf: url),
            let colors = try? JSONDecoder().decode([PadColor].self, from: data)
        else { return [] }
        return colors.filter { color in
            [color.page, color.image].allSatisfy {
                $0.scheme == "https" && $0.host?.hasSuffix(".playstation.com") == true
            }
        }
    }()
    static func match(model: DualSenseInfo.Model, code: String?) -> PadColor? {
        guard let code, code.count == 2 else { return nil }
        return catalog.first { $0.edge == (model == .edge) && $0.code == code }
    }
}

extension ControllerDisplay {
    var detected: PadColor? { PadColor.match(model: model, code: info?.colorCode) }
    var finish: PadColor? { manual ?? detected }
    func pose(keys: Set<PadKey>, connected: Bool) -> PadPose {
        var pose = PadPose(
            connected: connected, edge: finish?.edge ?? (model == .edge),
            keys: keys, sticks: sticks, triggers: triggers)
        if let finish { pose.paint = finish.paint }
        return pose
    }
}
