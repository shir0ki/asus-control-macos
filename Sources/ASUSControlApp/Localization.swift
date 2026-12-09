import Foundation
import ASUSControlCore

extension ThermalProfile {
    var zhName: String {
        switch self {
        case .silent:   return "静音"
        case .balanced: return "性能（平衡）"
        case .turbo:    return "增强（Turbo）"
        }
    }

    var zhShortName: String {
        switch self {
        case .silent:   return "静音"
        case .balanced: return "平衡"
        case .turbo:    return "增强"
        }
    }
}

extension TufRGBMode {
    var zhName: String {
        switch self {
        case .staticColor: return "常亮"
        case .breathe:     return "呼吸"
        case .colorCycle:  return "彩色循环"
        case .strobe:      return "闪烁"
        }
    }
}

extension TufRGBSpeed {
    var zhName: String {
        switch self {
        case .slow:   return "慢速"
        case .medium: return "中速"
        case .fast:   return "快速"
        }
    }
}

extension KeyboardBrightnessLevel {
    var zhName: String {
        switch self {
        case .off:    return "关闭 (0)"
        case .low:    return "低 (1)"
        case .medium: return "中 (2)"
        case .high:   return "高 (3)"
        }
    }
}

extension VerificationStatus {
    var zhName: String {
        switch self {
        case .verifiedOnCurrentHost:               return "本机已实测验证"
        case .verifiedInHostACPIPendingEvaluation: return "ACPI 已就绪（待求值）"
        case .routedViaHostSMMPendingProbe:        return "经 BIOS SMM（待探测）"
        case .documentedOnOtherModels:             return "其他机型文档支持"
        case .unsupportedOnCurrentHost:            return "本机不支持"
        }
    }
}
