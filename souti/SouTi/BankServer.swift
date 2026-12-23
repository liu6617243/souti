import Foundation
import Network

final class BankServer {
    static let shared = BankServer()
    static let defaultPort: UInt16 = 8787
    static let maxBodyBytes = 32 * 1024 * 1024

    private let queue = DispatchQueue(label: "com.souti.bankserver")
    private var listener: NWListener?
    private(set) var isRunning = false
    private(set) var port: UInt16 = 0
    var onStateChange: ((Bool, UInt16) -> Void)?

    private init() {}

    func start(preferredPort: UInt16 = BankServer.defaultPort) {
        queue.async { self.startLocked(preferredPort: preferredPort, allowFallback: true) }
    }

    func stop() {
        queue.async {
            self.stopLocked()
            self.isRunning = false
            self.port = 0
            self.notify()
        }
    }

    private func notify() {
        let running = isRunning
        let p = port
        DispatchQueue.main.async {
            self.onStateChange?(running, p)
        }
    }

    private func stopLocked() {
        if let l = listener {
            l.stateUpdateHandler = nil
            l.newConnectionHandler = nil
            l.cancel()
        }
        listener = nil
    }

    private func startLocked(preferredPort: UInt16, allowFallback: Bool) {
        stopLocked()
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort: NWEndpoint.Port
        if preferredPort == 0 {
            nwPort = NWEndpoint.Port.any
        } else if let p = NWEndpoint.Port(rawValue: preferredPort) {
            nwPort = p
        } else {
            nwPort = NWEndpoint.Port.any
        }
        do {
            let l = try NWListener(using: params, on: nwPort)
            listener = l
            l.stateUpdateHandler = { [weak self] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    self.isRunning = true
                    self.port = l.port?.rawValue ?? preferredPort
                    self.notify()
                case .failed:
                    if allowFallback && preferredPort != 0 {
                        self.startLocked(preferredPort: 0, allowFallback: false)
                    } else {
                        self.isRunning = false
                        self.port = 0
                        self.notify()
                    }
                default:
                    break
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                self?.handle(conn)
            }
            l.start(queue: queue)
        } catch {
            isRunning = false
            port = 0
            notify()
        }
    }

    private final class ConnState {
        var buffer = Data()
        var headerDone = false
        var method = ""
        var path = ""
        var query = ""
        var contentLength = 0
        var bodyStart = 0
        var expectContinue = false
        var continued = false
        var responded = false
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: queue)
        receive(conn, ConnState())
    }

    private func receive(_ conn: NWConnection, _ st: ConnState) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if st.responded { return }
            if let d = data, !d.isEmpty { st.buffer.append(d) }
            if !st.headerDone, let end = st.buffer.range(of: Data("\r\n\r\n".utf8)) {
                st.headerDone = true
                self.parseHeader(st, headerEnd: end.upperBound)
            }
            if st.headerDone {
                if st.expectContinue && !st.continued {
                    st.continued = true
                    conn.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                }
                if st.buffer.count >= st.bodyStart + st.contentLength {
                    self.route(conn, st)
                    return
                }
            }
            if error != nil || isComplete {
                if !st.responded {
                    self.sendJSON(conn, st, status: 400, obj: ["ok": false, "error": "请求不完整"])
                }
                return
            }
            if st.buffer.count > BankServer.maxBodyBytes + 128 * 1024 {
                self.sendJSON(conn, st, status: 413, obj: ["ok": false, "error": "文件过大，上限 32MB"])
                return
            }
            self.receive(conn, st)
        }
    }

    private func parseHeader(_ st: ConnState, headerEnd: Int) {
        st.bodyStart = headerEnd
        let headerData = st.buffer.subdata(in: st.buffer.startIndex..<(st.buffer.startIndex + headerEnd))
        guard let text = String(data: headerData, encoding: .utf8) else { return }
        let lines = text.components(separatedBy: "\r\n")
        if let first = lines.first {
            let parts = first.split(separator: " ")
            if parts.count >= 2 {
                st.method = String(parts[0]).uppercased()
                let target = String(parts[1])
                if let q = target.firstIndex(of: "?") {
                    st.path = String(target[..<q])
                    st.query = String(target[target.index(after: q)...])
                } else {
                    st.path = target
                }
            }
        }
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if k == "content-length" {
                st.contentLength = max(0, Int(v) ?? 0)
            } else if k == "expect" && v.lowercased() == "100-continue" {
                st.expectContinue = true
            }
        }
    }

    private func route(_ conn: NWConnection, _ st: ConnState) {
        let body: Data
        if st.contentLength > 0 {
            let s = st.buffer.startIndex + st.bodyStart
            body = st.buffer.subdata(in: s..<(s + st.contentLength))
        } else {
            body = Data()
        }
        if st.method == "OPTIONS" {
            sendRaw(conn, st, status: 204, contentType: "text/plain", body: Data())
            return
        }
        if st.method == "GET" && (st.path == "/" || st.path == "/index.html") {
            sendRaw(conn, st, status: 200, contentType: "text/html; charset=utf-8", body: Data(BankServer.html.utf8))
            return
        }
        if st.method == "GET" && st.path == "/api/bank" {
            if let m = BankStore.shared.meta {
                sendJSON(conn, st, status: 200, obj: metaDict(m))
            } else {
                sendJSON(conn, st, status: 200, obj: ["ok": true, "count": 0, "single": 0, "multiple": 0, "judge": 0, "source": "", "sha256": "", "updatedAt": ""])
            }
            return
        }
        if st.method == "POST" && st.path == "/api/bank" {
            let name = queryParam(st.query, "name") ?? "上传"
            do {
                let meta = try BankStore.shared.replace(data: body, source: "上传:" + name)
                sendJSON(conn, st, status: 200, obj: metaDict(meta))
            } catch {
                sendJSON(conn, st, status: 422, obj: ["ok": false, "error": error.localizedDescription])
            }
            return
        }
        sendJSON(conn, st, status: 404, obj: ["ok": false, "error": "not found"])
    }

    private func metaDict(_ m: BankMeta) -> [String: Any] {
        let iso = ISO8601DateFormatter()
        return [
            "ok": true,
            "count": m.count,
            "single": m.single,
            "multiple": m.multiple,
            "judge": m.judge,
            "source": m.source,
            "sha256": m.sha256,
            "updatedAt": iso.string(from: m.updatedAt)
        ]
    }

    private func queryParam(_ query: String, _ key: String) -> String? {
        for pair in query.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count >= 1 && kv[0] == key {
                let raw = kv.count > 1 ? kv[1] : ""
                return raw.removingPercentEncoding ?? raw
            }
        }
        return nil
    }

    private func sendJSON(_ conn: NWConnection, _ st: ConnState, status: Int, obj: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
        sendRaw(conn, st, status: status, contentType: "application/json; charset=utf-8", body: data)
    }

    private func sendRaw(_ conn: NWConnection, _ st: ConnState, status: Int, contentType: String, body: Data) {
        if st.responded { return }
        st.responded = true
        var head = "HTTP/1.1 \(status) \(BankServer.reason(status))\r\n"
        head += "Content-Type: \(contentType)\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Connection: close\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Access-Control-Allow-Origin: *\r\n"
        head += "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
        head += "Access-Control-Allow-Headers: Content-Type\r\n"
        head += "\r\n"
        var out = Data(head.utf8)
        out.append(body)
        conn.send(content: out, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 404: return "Not Found"
        case 413: return "Payload Too Large"
        case 422: return "Unprocessable Entity"
        default: return "OK"
        }
    }

    private static let html: String = #"""
<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>搜题 · 题库上传</title>
<style>
body{font-family:-apple-system,"PingFang SC",sans-serif;max-width:640px;margin:0 auto;padding:20px;color:#1c1c1e;background:#f7f7f9}
h1{font-size:20px;margin:0 0 8px}
p{font-size:14px;line-height:1.6;color:#3a3a3c}
.card{background:#fff;border-radius:12px;padding:16px;margin:12px 0;box-shadow:0 1px 3px rgba(0,0,0,.08)}
input[type=file]{width:100%;margin:8px 0 12px}
button{background:#0a84ff;color:#fff;border:0;border-radius:8px;padding:10px 16px;font-size:15px}
button:disabled{opacity:.5}
pre{background:#fff;border-radius:12px;padding:12px;font-size:12px;overflow:auto;white-space:pre-wrap;word-break:break-all;box-shadow:0 1px 3px rgba(0,0,0,.08)}
</style>
</head>
<body>
<h1>搜题 · 题库上传</h1>
<p>选择 <b>.xlsx</b> 文件，上传成功后会<b>全量替换</b>手机上现有的题库；上传失败则保留原题库。</p>
<div class="card">
<input type="file" id="f" accept=".xlsx">
<button id="b">上传并全量替换</button>
</div>
<p>当前题库：</p>
<pre id="info">加载中…</pre>
<pre id="out"></pre>
<script>
var f=document.getElementById('f'),b=document.getElementById('b'),info=document.getElementById('info'),out=document.getElementById('out');
function show(obj){out.textContent=JSON.stringify(obj,null,2);}
async function refresh(){
  try{
    var r=await fetch('/api/bank');var j=await r.json();
    info.textContent='题目 '+j.count+' 道（单选 '+j.single+' / 多选 '+j.multiple+' / 判断 '+j.judge+'）\n更新：'+(j.updatedAt||'-');
  }catch(e){info.textContent='读取失败：'+e;}
}
b.onclick=async function(){
  if(!f.files||!f.files.length){out.textContent='请先选择文件';return;}
  var file=f.files[0];
  b.disabled=true;out.textContent='上传中…';
  try{
    var r=await fetch('/api/bank?name='+encodeURIComponent(file.name),{method:'POST',headers:{'Content-Type':'application/octet-stream'},body:file});
    var j=await r.json();
    show(j);
    await refresh();
  }catch(e){out.textContent='上传失败：'+e;}
  b.disabled=false;
};
refresh();
</script>
</body>
</html>
"""#
}
