import CoreBluetooth
import Foundation

/// O Bluetooth do amp. Só leva e traz bytes: quem decide o que pode ser mandado é a página (Amp.send), que nunca grava nada.
final class Radio: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private static let service = CBUUID(string: "14839ac4-7d7e-415c-9a42-167340cf2339")
    private static let output = CBUUID(string: "ba04c4b2-892b-43be-b69c-5d13f2195392")
    private static let input = CBUUID(string: "0734594a-a8e7-4b1a-a6b1-cd5243059a57")
    typealias Reply = (Any?, String?) -> Void

    private let tell: ([String: Any]) -> Void
    private lazy var central = CBCentralManager(delegate: self, queue: .main)
    private var known: [String: CBPeripheral] = [:]
    private var whenOn: [(String?) -> Void] = []
    private var amp: CBPeripheral?
    private var out: CBCharacteristic?
    private var connecting: Reply?
    private var attempt = 0
    private var scanAll = false
    private var waiting: [(Data, Reply)] = []

    init(tell: @escaping ([String: Any]) -> Void) { self.tell = tell }

    func handle(_ what: String, _ m: [String: Any], _ reply: @escaping Reply) {
        let id = m["id"] as? String ?? ""
        switch what {
        case "ble.scan":
            scanAll = m["all"] as? Bool ?? false
            ready { [self] problem in
                if let problem { return reply(nil, problem) }
                // ligado ao iPhone por outro app, ele não se anuncia
                for p in central.retrieveConnectedPeripherals(withServices: [Radio.service]) { found(p, p.name) }
                central.scanForPeripherals(withServices: nil)
                reply(nil, nil)
            }
        case "ble.stopScan":
            if central.state == .poweredOn { central.stopScan() }
            reply(nil, nil)
        case "ble.connect":
            ready { [self] problem in if let problem { reply(nil, problem) } else { connect(id, reply) } }
        case "ble.disconnect":
            attempt += 1
            finish("Cancelado.")
            if let amp { central.cancelPeripheralConnection(amp) }
            drop()
            reply(nil, nil)
        case "ble.write":
            guard let hex = m["hex"] as? String, let data = Data(hex: hex), amp != nil, out != nil else { return reply(nil, "Sem conexão com o amp.") }
            waiting.append((data, reply))
            flush()
        default: reply(nil, "pedido desconhecido")
        }
    }

    private func ready(_ then: @escaping (String?) -> Void) {
        switch central.state {
        case .poweredOn: then(nil)
        case .unknown, .resetting: whenOn.append(then)
        default: then(problem)
        }
    }
    private var problem: String {
        switch central.state {
        case .unauthorized: return "Libere o Bluetooth do CODE Control nos Ajustes do iPhone."
        case .unsupported: return "Este aparelho não tem Bluetooth."
        default: return "Ligue o Bluetooth do iPhone."
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .unknown || central.state == .resetting { return }
        let text = central.state == .poweredOn ? nil : problem
        let all = whenOn
        whenOn = []
        all.forEach { $0(text) }
        if let text { finish(text); lost() }
    }

    private func found(_ p: CBPeripheral, _ name: String?) {
        known[p.identifier.uuidString] = p
        tell(["type": "ble.found", "id": p.identifier.uuidString, "name": name ?? ""])
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? p.name
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        if name?.uppercased().hasPrefix("CODE") == true || services.contains(Radio.service) || scanAll && name != nil { found(p, name) }
    }

    private func connect(_ id: String, _ reply: @escaping Reply) {
        finish("Cancelado.")
        guard let p = known[id] ?? UUID(uuidString: id).flatMap({ central.retrievePeripherals(withIdentifiers: [$0]).first }) else { return reply(nil, "Não achei esse amp. Procure de novo.") }
        known[id] = p
        if let amp, amp != p { central.cancelPeripheralConnection(amp) }
        (amp, out, connecting) = (p, nil, reply)
        p.delegate = self
        attempt += 1
        let mine = attempt
        central.connect(p)
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [self] in
            guard mine == attempt, connecting != nil else { return }
            central.cancelPeripheralConnection(p)
            finish("O amp não respondeu. Ele está ligado e perto?")
        }
    }

    private func finish(_ problem: String?) {
        let reply = connecting
        connecting = nil
        reply?(nil, problem)
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) { if p == amp { p.discoverServices([Radio.service]) } }
    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { if p == amp { finish(error?.localizedDescription ?? "Não conectou.") } }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p == amp else { return }
        finish(error?.localizedDescription ?? "A conexão caiu.")
        lost()
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == Radio.service }) else { return refuse(p) }
        p.discoverCharacteristics([Radio.output, Radio.input], for: s)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let all = service.characteristics ?? []
        guard let o = all.first(where: { $0.uuid == Radio.output }), let i = all.first(where: { $0.uuid == Radio.input }) else { return refuse(p) }
        out = o
        p.setNotifyValue(true, for: i)
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard p == amp, c.uuid == Radio.input else { return }
        finish(error?.localizedDescription)
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p == amp, let value = c.value, !value.isEmpty else { return }
        tell(["type": "ble.value", "id": p.identifier.uuidString, "hex": value.map { String(format: "%02x", $0) }.joined()])
    }
    private func refuse(_ p: CBPeripheral) {
        central.cancelPeripheralConnection(p)
        finish("Esse aparelho não é um CODE.")
    }

    // um comando por vez, na ordem, no ritmo que o rádio aguenta
    private func flush() {
        guard let amp, let out else { return }
        if out.properties.contains(.writeWithoutResponse) {
            while !waiting.isEmpty, amp.canSendWriteWithoutResponse {
                let (data, reply) = waiting.removeFirst()
                amp.writeValue(data, for: out, type: .withoutResponse)
                reply(nil, nil)
            }
        } else if let (data, _) = waiting.first, !writing {
            writing = true
            amp.writeValue(data, for: out, type: .withResponse)
        }
    }
    private var writing = false
    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { flush() }
    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard writing, !waiting.isEmpty else { return }
        writing = false
        waiting.removeFirst().1(nil, error?.localizedDescription)
        flush()
    }

    private func lost() {
        let id = amp?.identifier.uuidString
        drop()
        if let id { tell(["type": "ble.off", "id": id]) }
    }
    private func drop() {
        let all = waiting
        (waiting, out, writing) = ([], nil, false)
        all.forEach { $0.1(nil, "Sem conexão com o amp.") }
    }
}

private extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        self.init()
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
            append(b)
            i = j
        }
    }
}
