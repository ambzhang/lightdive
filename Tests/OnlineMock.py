"""Exercise the production streaming driver on a simulated desktop. No credentials or outside connections."""
import json
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Service(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        try:
            self.run_turn()
        except (BrokenPipeError, ConnectionResetError):
            pass

    def run_turn(self):
        length = int(self.headers['Content-Length'])
        raw = self.rfile.read(length)
        if len(raw) != length:  # client cancelled a losing stream
            return
        payload = json.loads(raw)
        assert payload["model"] == "fake" and not self.headers.get('Authorization')
        if 'tools' not in payload:
            if self.path == '/responses':
                parts = payload['input'][0]['content']
                assert len(parts) == 1 and parts[0]['type'] == 'input_text'
                phrase = parts[0]['text']
            else:
                phrase = payload['messages'][-1]['content']
            assert phrase in ('background', 'look', 'look here', 'slow')
            if phrase == 'slow':
                time.sleep(.12)
            answer = json.dumps(dict(addressed=.1 if phrase=='background' else .9,
                                    actionable=.2 if phrase=='look' else .95, think=True, plan="test only"))
            body = json.dumps(dict(output_text=answer)).encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        assert payload['tools'] and payload["stream"]
        chat = self.path == "/chat/completions"
        if chat:
            content = payload['messages'][-1]['content']
        else:
            assert self.path == "/responses" and payload["store"] is False
            content = payload['input'][-1]['content']
        task = json.loads(content[0]['text'])
        assert len(content) == 2
        command = task['current_user_request']
        trail = task['results']
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()

        def emit(obj):
            self.wfile.write(('data:' + json.dumps(obj, ensure_ascii=False) + '\n\n').encode())
            self.wfile.flush()

        def delta(text):
            if chat:
                call = {"index": 0, "function": {"name": "act", "arguments": text}}
                emit({"choices": [{"delta": {"tool_calls": [call]}}]})
            else:
                emit({"type": "response.function_call_arguments.delta", "delta": text})

        if "断流" in command:
            delta('{"steps":[{"action":"click","x":500,')
            return
        if "取消" in command:
            time.sleep(0.32)
        if "重新定位" in command:
            if trail:
                assert any("Target moved" in row for row in trail)
                delta('{"steps":[{"action":"answer","text":"relocated"}]}')
            else:
                time.sleep(0.25)
                delta('{"steps":[{"action":"click","x":500,"y":500}]}')
        elif "放大" in command:
            if not trail:
                delta('{"steps":[{"action":"click","x":980,"y":990,"small":true}]}')
            elif len(trail)==1:
                assert "crop" in task["observation"]
                delta('{"steps":[{"action":"click","x":500,"y":500}]}')
            else:
                delta('{"steps":[{"action":"done","text":"refined"}]}')
        elif "标注演练" in command:
            delta('{"steps":[{"action":"circle","id":"a","x":100,"y":200,"x2":210,"y2":300},')
            delta('{"action":"reply","id":"r","x":230,"y":250,"text":"here","finished":true}]}')
        elif "候选" in command:
            if trail:
                assert "beta" in trail[-1]
                delta('{"steps":[{"action":"answer","text":"beta"}]}')
            else:
                delta('{"steps":[{"action":"select","text":"pick","options":["alpha","beta"]}]}')
        elif trail:
            delta('{"steps":[{"action":"done","text":"verified"}]}')
        else:
            delta('{"steps":[{"action":"click","x":50,"y":60},')
            time.sleep(0.45)
            delta('{"action":"type","value":"test"}]}')
        usage = {'input_tokens': 42, 'output_tokens': 8}
        if chat:
            emit({'choices': [{'finish_reason': 'tool_calls'}]})
            emit({'choices': [], 'usage': usage})
            self.wfile.write(b'data: [DONE]\n\n')
        else:
            emit({'type': 'response.completed', 'response': {'status': 'completed', 'usage': usage}})


if __name__ == '__main__':
    with ThreadingHTTPServer(('127.0.0.1', 0), Service) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            subprocess.run(['.build/local-tests', '--loopback', str(server.server_port)], check=True, timeout=45)
        finally:
            server.shutdown()
