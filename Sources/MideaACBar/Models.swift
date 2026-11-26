import Foundation

struct ACDevice: Identifiable, Codable, Equatable {
    let id: Int64
    var name: String
    var ip: String
    var online: Bool
    var power: Bool
    var targetTemperature: Double
    var indoorTemperature: Double?
    var mode: Int       // 0=off, 1=auto, 2=cool, 3=dry, 4=heat, 5=fan_only
    var fanSpeed: Int   // 102=auto, 40=low, 60=medium, 80=high, 20=silent
    var minTemperature: Double
    var maxTemperature: Double
    var eco: Bool
    var sleep: Bool
    var swing: Bool
    var connecting: Bool?

    var isConnecting: Bool { connecting ?? false }

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case ip
        case online
        case power
        case targetTemperature = "target_temperature"
        case indoorTemperature = "indoor_temperature"
        case mode
        case fanSpeed = "fan_speed"
        case minTemperature = "min_temperature"
        case maxTemperature = "max_temperature"
        case eco
        case sleep
        case swing
        case connecting
    }
}

enum ACMode: Int, CaseIterable, Identifiable {
    case auto = 1
    case cool = 2
    case dry = 3
    case heat = 4
    case fanOnly = 5

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .auto: return "自动"
        case .cool: return "制冷"
        case .dry: return "除湿"
        case .heat: return "制热"
        case .fanOnly: return "送风"
        }
    }

    var cliName: String {
        switch self {
        case .auto: return "auto"
        case .cool: return "cool"
        case .dry: return "dry"
        case .heat: return "heat"
        case .fanOnly: return "fan"
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "a.circle"
        case .cool: return "snowflake"
        case .dry: return "drop.fill"
        case .heat: return "flame.fill"
        case .fanOnly: return "wind"
        }
    }
}

enum ACFanSpeed: Int, CaseIterable, Identifiable {
    case auto = 102
    case low = 40
    case medium = 60
    case high = 80

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .auto: return "自动"
        case .low: return "低风"
        case .medium: return "中风"
        case .high: return "高风"
        }
    }

    var cliName: String {
        switch self {
        case .auto: return "auto"
        case .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        }
    }

    static func nearest(to value: Int) -> ACFanSpeed {
        if value >= 95 { return .auto }
        if value >= 70 { return .high }
        if value >= 50 { return .medium }
        return .low
    }
}

struct BridgeResponse<T: Decodable>: Decodable {
    let ok: Bool
    let error: String?
    let configured: Bool?
    let data: T?
}
