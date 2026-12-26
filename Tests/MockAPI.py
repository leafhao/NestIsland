"""Local-only Chat Completions fixture for the app's integration test."""
import json, http.server, os, subprocess, threading, time
calls = []
class Mock(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass
    def do_GET(self):
        assert self.headers.get('Content-Length', '0') == '0'
        assert self.path.startswith('/prefix/v1/models'),self.path
        key=self.headers.get('Authorization')
        calls.append(key or 'public')
        if key=='Bearer reject':
            self.send_error(401)
            return
        if key=='Bearer wait':
            time.sleep(.4)
        if key=='Bearer moved':
            self.send_response(307)
            self.send_header('Location','/other')
            self.end_headers()
            return
        if key=='Bearer empty':
            items=[]
        elif key is None:
            items=[{'id':'solo'}]
        else:
            items=[{'id':'alpha-10'},{'id':'alpha-2'},{'id':'alpha-2'},{'id':''},{'id':'other'},{'id':42}]
        data=json.dumps({'data':items}).encode()
        self.send_response(200)
        self.send_header('Content-Type','application/json')
        self.end_headers()
        try: self.wfile.write(data)
        except (BrokenPipeError,ConnectionResetError): pass
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        payload = body['messages'][-1]['content']
        calls.append(body['model'])
        assert self.path == '/v1/chat/completions'
        if body['model']=='probe':
            assert self.path == '/v1/chat/completions'
            assert self.headers['Authorization'] == 'Bearer local-test'
            assert body['messages'] == [{'role':'user','content':'Reply with OK.'}]
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b'{"choices":[{"message":{"content":"OK"}}]}')
            return
        assert payload == '要求\n原图、复现步骤、运行日志\n\n候选名称\n1. 原图.png\n2. 文字附件（正文隐藏）'
        assert self.headers['Authorization'] == 'Bearer local-test'
        if body['model'] == 'redirect':
            self.send_response(307)
            self.send_header('Location', '/other')
            self.end_headers()
            return
        if body['model'] == 'slow':
            time.sleep(0.5)
        rows = [{'label':'原图','index':1},{'label':'复现步骤','index':2},{'label':'运行日志','index':999}]
        data = json.dumps({'choices':[{'message':{'content':json.dumps({'items':rows})}}]}).encode()
        self.send_response(200)
        self.send_header('Content-Type','application/json')
        self.end_headers()
        try: self.wfile.write(data)
        except (BrokenPipeError,ConnectionResetError): pass
with http.server.ThreadingHTTPServer(('127.0.0.1',0),Mock) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    binary = os.environ.get('NESTISLAND_TEST_BINARY', 'build/NestIsland.app/Contents/MacOS/NestIsland')
    subprocess.run([binary,'--api-test',str(server.server_port)],check=True,timeout=15)
    server.shutdown()
    assert calls == ['sample','redirect','slow','probe','Bearer catalog','Bearer reject','Bearer moved','Bearer empty','Bearer wait','public',
                     'probe','probe','Bearer catalog'],calls
    print('Loopback payload, headers, model discovery, deferred credentials, no redirects, cancellation passed')
