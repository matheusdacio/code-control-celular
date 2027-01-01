# O mínimo do Stryx Mesa, para conferir no simulador se o app lê a rede: muda de música sozinho depois de 8 s.
import json, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
start = time.time()
class H(BaseHTTPRequestHandler):
    def do_GET(self):
        ouvir = self.path.startswith("/api/ouvir")
        self.send_response(200); self.send_header("content-type", "text/event-stream" if ouvir else "application/json"); self.end_headers()
        if not ouvir:
            return self.wfile.write(json.dumps({"versao": 1, "evento": {"nome": "Teste"}, "musicas": [{"id": "a", "titulo": "Música Um"}, {"id": "b", "titulo": "Música Dois"}]}).encode())
        while True:
            show = {"versao": 1, "atual": int(time.time() - start > 8), "posso": True}
            self.wfile.write(("data: " + json.dumps({"estado": "liberado", "nome": "Teste", "show": show}) + "\n\n").encode()); self.wfile.flush(); time.sleep(1)
ThreadingHTTPServer(("127.0.0.1", 4747), H).serve_forever()
