import Foundation

public extension ProcessInfo {
    var supportsTXM: Bool {
#if os(tvOS)
        return txmPresence.isPresent == true
#else
        guard #available(iOS 26.0, *) else { return false }
        if let detected = txmPresence.isPresent { return detected }
        guard let identifier = machineIdentifier else { return false }
        if #available(iOS 27.0, *) {
            return identifier != "iPad8,11" && identifier != "iPad8,12"
        }
        let parts = identifier.drop(while: { !$0.isNumber }).split(separator: ",")
        guard parts.count == 2, let major = Int(parts[0]), let minor = Int(parts[1]) else { return false }
        if identifier.hasPrefix("iPad") {
            return major > 14 || (major == 14 && minor >= 5)
        }
        return identifier.hasPrefix("iPhone") && (major > 14 || (major == 14 && minor >= 2))
#endif
    }
}
