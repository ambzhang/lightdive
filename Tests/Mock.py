"""Loopback-only test doubles. No desktop access, real API key or Internet required."""
import base64
import json
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(self, *a):
        pass
    def handle(self):
        # Cancellation closes an existing keep-alive socket before the next request.
        try:
            super().handle()
        except (ConnectionResetError, BrokenPipeError):
            pass
    def do_GET(self):
        # Local RFC 6455 fixture. No API credentials, microphone or remote hosts.
        import hashlib,struct
        assert self.path=='/realtime?intent=transcription'
        assert self.headers['Authorization']=='Bearer fixture-key'
        key=self.headers['Sec-WebSocket-Key']+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
        self.send_response(101)
        self.send_header('Upgrade','websocket')
        self.send_header('Connection','Upgrade')
        self.send_header('Sec-WebSocket-Accept',base64.b64encode(hashlib.sha1(key.encode()).digest()).decode())
        self.end_headers()
        self.close_connection=True
        def read():
            a,b=self.rfile.read(2)
            assert (a & 15)==1 and (b&128)
            n=b&127
            if n==126:n=struct.unpack('!H',self.rfile.read(2))[0]
            if n==127:n=struct.unpack('!Q',self.rfile.read(8))[0]
            mask=self.rfile.read(4)
            return json.loads(bytes(v^mask[i%4] for i,v in enumerate(self.rfile.read(n))))
        def emit(**event):
            data=json.dumps(event,ensure_ascii=False).encode()
            n=len(data)
            prefix=bytes([129,n]) if n<126 else bytes([129,126])+struct.pack('!H',n)
            self.wfile.write(prefix+data)
            self.wfile.flush()
        config=read()
        assert config['type']=='session.update' and config['session']['type']=='transcription'
        fmt=config['session']['audio']['input']
        assert fmt['format']=={'type':'audio/pcm','rate':24000} and fmt['turn_detection'] is None
        tr=fmt['transcription']
        assert tr['model']=='gpt-live-transcribe' and tr['languages']==['zh-cn'] and '测试词' in tr['keywords']
        emit(type='session.updated')
        for turn in ('a','b'):
            msg=read()
            assert msg['type']=='input_audio_buffer.append' and len(base64.b64decode(msg['audio']))>=4800
            assert read()['type']=='input_audio_buffer.commit'
            emit(type='input_audio_buffer.committed',item_id=turn)
        emit(type='conversation.item.input_audio_transcription.delta',item_id='a',delta='打开')
        emit(type='conversation.item.input_audio_transcription.completed',item_id='b',transcript='下一页')
        emit(type='conversation.item.input_audio_transcription.completed',item_id='a',transcript='打开系统设置')
        self.rfile.read(2)

    def do_POST(self):
        try:
            self.handle_query()
        except (ConnectionResetError, BrokenPipeError):
            pass
        except Exception as exc:
            print('Fixture error', repr(exc), file=sys.stderr)
            self.send_error(400)

    def send_payload(self, blob, kind='application/json', status=200):
        self.send_response(status)
        self.send_header('Content-Type', kind)
        self.send_header('Content-Length', str(len(blob)))
        self.end_headers()
        self.wfile.write(blob)
        self.wfile.flush()

    def handle_query(self):
        payload = json.loads(self.rfile.read(int(self.headers['content-length'])))
        variant = self.path.split('/')[1]
        stream = payload.get('stream', 'alt=sse' in self.path)
        result = '红色圆形'
        if variant in ('multi', 'repeat', 'typing', 'purchase'):
            content = json.loads(payload['messages'][1]['content'][0]['text'])
            steps = content['completed_steps']
            if steps and variant != 'repeat':
                result = json.dumps({'action':'done','text':'finished'})
            elif variant == 'typing':
                result = json.dumps({'action':'type','value':'unit input'})
            else:
                result = json.dumps({'action':'click','x':500,'y':450,'text':'Pay' if variant == 'purchase' else 'Next'})
        intent_request = bool(variant.startswith('chatflow') and isinstance(payload['messages'][1]['content'], str))
        if intent_request:
            assert payload['messages'][0]['content'].startswith('Interpret a spoken request')
            plan=json.loads(payload['messages'][1]['content'])
            if variant=='chatflow-meaning':
                assert plan['lastChatApp']=='微信'
                result=json.dumps(dict(intent='send',target='list',index=1,app='微信',body='好的'))
            elif variant=='chatflow-question':
                result=json.dumps(dict(intent='answer',answer='只是提问'))
            elif variant=='chatflow-active':
                result=json.dumps(dict(intent='send',target='current',body='好的'))
            else:
                result=json.dumps(dict(intent='asParsed'))
        elif variant.startswith('chatflow'):
            task = json.loads(payload['messages'][1]['content'][0]['text'])
            stage = task['stage']
            listing=variant in ('chatflow-position','chatflow-meaning','chatflow-active','chatflow-changed')
            if listing:
                assert task['application']=='微信' and 'contact' not in task
                assert stage in ('list','editor','dispatch','verify')
                if stage=='list': assert task['position']=='1'
                who='模拟置顶群'
            elif variant=='chatflow-group':
                assert task['application']=='微信' and task['kind']=='group'
                who='每天慢跑十公里'
            elif variant in ('chatflow-context','chatflow-filehelper'):
                assert task['application']=='微信'
                helper = variant=='chatflow-filehelper'
                assert ("built-in self-chat" in payload['messages'][0]['content']) == helper
                who='文件传输助手' if helper else '陈熙'
            else:
                assert task['application']=='钉钉测试窗口'
                who='测试联系人'
            body = '好的' if listing else ('我是小助手' if variant=='chatflow-group' else '你好')
            observed = {
                'list': dict(state='list', rows=[dict(name='个人甲', x=150,y=290,direct=True),dict(name='模拟置顶群',x=135,y=105,group=True)]),
                'search': dict(state='search', x=100, y=100, empty=True),
                'contact': dict(state='contact', x=180, y=310, matches=1, name=who, direct=True),
                'editor': dict(state='editor', x=520, y=780, header=who, direct=True, empty=True),
                'dispatch': dict(state='dispatch', x=920, y=920, button='send', draft=body, header=who, direct=True),
                'verify': dict(state='verify', empty=True, sent=True, outgoing=body, header=who, direct=True)
            }[stage]
            if stage=='contact':
                assert task['contact']==who
                if variant=='chatflow-duplicate': observed['matches']=2
            if stage=='editor':
                if variant=='chatflow-wrong': observed['header']='另一人'
                if variant=='chatflow-busy': observed['empty']=False
            if stage=='dispatch':
                if variant=='chatflow-draft': observed['draft']='错误内容'
                if variant=='chatflow-injected': observed=dict(action='click', x=100, y=100)
                if variant=='chatflow-return': observed['button']='return'
            if listing and stage!='list':
                observed.pop('direct')
                observed.update(group=True, header='模拟置顶群 (20)')
                if variant=='chatflow-changed': observed['header']='新来的会话'
            if variant=='chatflow-group' and stage=='contact':
                assert 'rows' in payload['messages'][0]['content']
                observed=dict(state='contact', rows=[
                    dict(name='每天慢跑20公里', group=True, x=110, y=121),
                    dict(name='每天慢跑十公里', direct=True, x=140, y=220),
                    dict(name='每天慢跑10公里', group=True, x=180, y=310)])
            if variant=='chatflow-group' and stage in ('editor','dispatch','verify'):
                observed.pop('direct')
                observed.update(group=True, header='每天慢跑10公里 (26)')
            if stage=='verify' and variant=='chatflow-uncertain': observed['sent']=False
            result=json.dumps(observed)
        if variant=='route':
            part=payload['messages'][1]['content']
            if isinstance(part,str):
                result=json.dumps({'app':'My App'})
            else:
                result=json.dumps({'action':'done','text':'finished'})
        if variant == 'failure':
            self.send_payload(b'{"error":{"message":"bad unit-test-key"}}',status=401)
            return
        if variant == 'redirect':
            self.send_response(307)
            self.send_header('Location','/chat/v1/chat/completions')
            self.send_header('Content-Length','0')
            self.end_headers()
            return
        if variant == 'slow':
            time.sleep(1.3)
        if variant in ['cut','fenced','partial']:
            result = '{"action":"click","x":22,"y":33}'
            if variant == 'fenced':
                result = chr(96)*3 + "json\n"+result+"\n"+chr(96)*3
        if variant == 'responses':
            assert self.path.endswith('/responses') and not payload['store']
            assert self.headers['Authorization'] == 'Bearer unit-test-key'
            img = payload['input'][0]['content'][1]['image_url'].split(',')[1]
            complete = {'output':[{'content':[{'type':'output_text','text':result}]}]}
            pieces = [{'type':'response.output_text.delta','delta':part} for part in result]+[{'type':'response.completed'}]
        elif variant == 'claude':
            assert self.path.endswith('/messages') and self.headers['x-api-key'] == 'unit-test-key'
            img = payload['messages'][0]['content'][0]['source']['data']
            complete = {'content':[{'type':'text','text':result}]}
            pieces = [{'type':'content_block_delta','delta':{'text':part}} for part in result]+[{'type':'message_stop'}]
        elif variant == 'gemini':
            assert 'models/unit:' in self.path and self.headers['x-goog-api-key'] == 'unit-test-key'
            img = payload['contents'][0]['parts'][0]['inline_data']['data']
            complete = {'candidates':[{'content':{'parts':[{'text':'hidden','thought':True},{'text':result}]},'finishReason':'STOP'}]}
            pieces = [{'candidates':[{'content':{'parts':[{'text':part}]}}]} for part in result]
            pieces[-1]['candidates'][0]['finishReason']='STOP'
        else:
            assert self.path.endswith('/chat/completions')
            if not intent_request and variant != 'text' and not (variant=='route' and isinstance(payload['messages'][1]['content'],str)):
                img = payload['messages'][1]['content'][1]['image_url']['url'].split(',')[1]
            else:
                assert isinstance(payload['messages'][1]['content'],str)
                img = ''
            complete={'choices':[{'message':{'content':result},'finish_reason':'length' if variant=='partial' else 'stop'}]}
            pieces=[{'choices':[{'delta':{'content':part}}]} for part in result]
            if variant not in ['cut','fenced']:
                pieces.append({'choices':[{'delta':{},'finish_reason':'stop'}]})
        if not intent_request and variant not in ('text','route'):
            assert base64.b64decode(img).startswith(b'\xff\xd8')
        if not stream:
            self.send_payload(json.dumps(complete,ensure_ascii=False).encode())
            return
        lines = ''.join('data: '+json.dumps(item,ensure_ascii=False)+'\n\n' for item in pieces)
        self.send_payload(lines.encode(),kind='text/event-stream; charset=utf-8')

if __name__ == '__main__':
    with ThreadingHTTPServer(('127.0.0.1',0), Handler) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        try:
            rc = subprocess.run(['.build/tests',str(server.server_port)],timeout=100).returncode
        finally:
            server.shutdown()
        sys.exit(rc)
