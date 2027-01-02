import Foundation

extension DDISession {
    convenience init(pairingFilePath: String, configuration: StikJIT.Configuration) {
        self.init(method: .current, acquire: {
            try DebugTransport.makeTunnel(pairingFilePath: pairingFilePath,
                                          address: configuration.deviceAddress,
                                          port: configuration.rsdPort)
        }, release: { $0.free() })
    }
}
