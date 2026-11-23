#!/usr/bin/env python3
"""Local OpenAI-compatible server for the gptme PoC. Returns ONE save block
(triggering a file edit = last assistant action) then plain text."""
import json, time, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
FENCE="`"*3
SAVE=("I'll update the file.\n\n"+FENCE+"save a.py\n"+'print("edited by agent")\n'+FENCE+"\n")
DONE="Done."
_n={"i":0}
def nxt():
    _n["i"]+=1
    return SAVE if _n["i"]==1 else DONE
class H(BaseHTTPRequestHandler):
    def log_message(self,*a): pass
    def _j(self,o,c=200):
        b=json.dumps(o).encode(); self.send_response(c)
        self.send_header("Content-Type","application/json"); self.send_header("Content-Length",str(len(b)))
        self.end_headers(); self.wfile.write(b)
    def do_GET(self):
        if "models" in self.path:
            self._j({"object":"list","data":[{"id":"local/fake","object":"model"},{"id":"fake","object":"model"}]})
        else: self._j({"ok":True})
    def do_POST(self):
        n=int(self.headers.get("Content-Length",0)); body=self.rfile.read(n) if n else b"{}"
        try: stream=json.loads(body).get("stream",False)
        except Exception: stream=False
        r=nxt(); print("[fake] completion #%d stream=%s"%(_n["i"],stream),flush=True)
        if stream:
            self.send_response(200); self.send_header("Content-Type","text/event-stream"); self.end_headers()
            cr=int(time.time())
            def ch(d,f=None):
                self.wfile.write(("data: "+json.dumps({"id":"c","object":"chat.completion.chunk","created":cr,"model":"local/fake","choices":[{"index":0,"delta":d,"finish_reason":f}]})+"\n\n").encode()); self.wfile.flush()
            ch({"role":"assistant","content":""}); ch({"content":r}); ch({},"stop")
            self.wfile.write(b"data: [DONE]\n\n"); self.wfile.flush()
        else:
            self._j({"id":"c","object":"chat.completion","created":int(time.time()),"model":"local/fake",
                     "choices":[{"index":0,"message":{"role":"assistant","content":r},"finish_reason":"stop"}],
                     "usage":{"prompt_tokens":5,"completion_tokens":5,"total_tokens":10}})
if __name__=="__main__":
    print("[fake] http://127.0.0.1:8130",flush=True); HTTPServer(("127.0.0.1",8130),H).serve_forever()
