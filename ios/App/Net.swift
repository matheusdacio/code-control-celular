import Foundation

/// Conversa com o Stryx Mesa na rede da banda, que usa http simples. Um pedido comum, ou um que fica ouvindo linha por linha.
final class Net: NSObject, URLSessionDataDelegate {
    private let tell: ([String: Any]) -> Void
    private var listeners: [Int: (id: String, task: URLSessionDataTask, rest: Data)] = [:]
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        c.timeoutIntervalForResource = 7 * 24 * 3600
        c.allowsCellularAccess = false
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }()

    init(tell: @escaping ([String: Any]) -> Void) { self.tell = tell }

    func handle(_ what: String, _ m: [String: Any], _ reply: @escaping (Any?, String?) -> Void) {
        if what == "stop" {
            for (key, l) in listeners where l.id == m["id"] as? String { listeners[key] = nil; l.task.cancel() }
            return reply(nil, nil)
        }
        guard let text = m["url"] as? String, let url = URL(string: text), url.scheme == "http" else { return reply(nil, "endereço inválido") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        switch what {
        case "listen":
            guard let id = m["id"] as? String else { return reply(nil, "pedido inválido") }
            let task = session.dataTask(with: request)
            listeners[task.taskIdentifier] = (id, task, Data())
            task.resume()
            reply(nil, nil)
        case "http":
            request.httpMethod = m["method"] as? String ?? "GET"
            request.timeoutInterval = ((m["ms"] as? NSNumber)?.doubleValue ?? 1000) / 1000
            for (k, v) in m["headers"] as? [String: String] ?? [:] { request.setValue(v, forHTTPHeaderField: k) }
            request.httpBody = (m["body"] as? String)?.data(using: .utf8)
            session.dataTask(with: request) { data, response, error in
                DispatchQueue.main.async {
                    guard let r = response as? HTTPURLResponse, let data, error == nil else { return reply(nil, error?.localizedDescription ?? "sem resposta") }
                    reply(["status": r.statusCode, "text": String(decoding: data, as: UTF8.self)], nil)
                }
            }.resume()
        default: reply(nil, "pedido desconhecido")
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        completionHandler((response as? HTTPURLResponse)?.statusCode == 200 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard var l = listeners[dataTask.taskIdentifier] else { return }
        l.rest.append(data)
        var lines: [String] = []
        while let end = l.rest.firstIndex(of: 10) {
            lines.append(String(decoding: l.rest[l.rest.startIndex..<end], as: UTF8.self))
            l.rest = Data(l.rest[l.rest.index(after: end)...])
        }
        listeners[dataTask.taskIdentifier] = l
        for line in lines { tell(["type": "line", "id": l.id, "text": line]) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let l = listeners.removeValue(forKey: task.taskIdentifier) { tell(["type": "end", "id": l.id]) }
    }
}
