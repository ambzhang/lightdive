"""Two local peers. Supply the path of a test build on argv. No STUN/TURN,
devices or public HTTP services. Only the synthetic signal source is accepted."""
import asyncio, json, sys
from aiortc import RTCConfiguration, RTCPeerConnection, RTCSessionDescription
from aiortc.mediastreams import MediaStreamError

import aioice.ice

# Only bind to localhost on both peers.
aioice.ice.get_host_addresses = lambda **_: ["127.0.0.1"]


async def main():
    peer = RTCPeerConnection(RTCConfiguration(iceServers=[]))
    counts = dict(video=0, audio=0, nonSilent=0)
    pictures = set()
    positions = set()
    drains = []
    channels = []

    async def drain(track):
        try:
            while True:
                frame = await track.recv()
                counts[track.kind] += 1
                if track.kind == 'video':
                    pictures.add(hash(bytes(frame.planes[0])))
                    thumb = frame.reformat(width=64, height=36, format='rgb24')
                    pixels = bytes(thumb.planes[0])
                    row = 18 * thumb.planes[0].line_size
                    red = [x for x in range(64) if pixels[row + 3*x] > 180 and
                           max(pixels[row+3*x+1:row+3*x+3]) < 90]
                    if len(red) >= 14:
                        positions.add(sum(red)//len(red))
                elif any(bytes(frame.planes[0])[:512]):
                    counts['nonSilent'] += 1
        except MediaStreamError:
            return

    @peer.on("track")
    def track(t):
        drains.append(asyncio.create_task(drain(t)))

    @peer.on("connectionstatechange")
    def state():
        print('Receiver',peer.connectionState,flush=True)

    @peer.on("datachannel")
    def channel(c):
        assert c.label=='oai-events'
        channels.append(c)
        c.send(json.dumps(dict(type='session.started')))
        @c.on("message")
        def message(data):
            if data=='ping':
                c.send(json.dumps(dict(type='pong')))
            if data=='stats':
                c.send(json.dumps(dict(type='stats', **counts)))

    async def handle(reader,writer):
        try:
            header = (await reader.readuntil(b'\r\n\r\n')).decode()
            assert header.startswith('POST /test ')
            n = int(next(x.split(':',1)[1] for x in header.splitlines() if x.lower().startswith('content-length:')))
            assert n < 80000
            sdp = (await reader.readexactly(n)).decode()
            assert 'H264/90000' in sdp and 'opus/48000' in sdp.lower()
            await peer.setRemoteDescription(RTCSessionDescription(sdp=sdp, type='offer'))
            await peer.setLocalDescription(await peer.createAnswer())
            payload = peer.localDescription.sdp.encode()
            writer.write(f'HTTP/1.1 200 OK\r\nContent-Length: {len(payload)}\r\nConnection: close\r\n\r\n'.encode()+payload)
            await writer.drain()
        finally:
            writer.close()

    server = await asyncio.start_server(handle,'127.0.0.1',0)
    try:
        port = server.sockets[0].getsockname()[1]
        child = await asyncio.create_subprocess_exec(sys.argv[1],'--rtc-loopback',str(port))
        try:
            code = await asyncio.wait_for(child.wait(), 45)
        finally:
            if child.returncode is None:
                child.terminate()
                await child.wait()
        print('Decoded',counts,'distinct pictures',len(pictures))
        assert len(positions) > 5 and max(positions)-min(positions) > 10
        print("Red disc positions", len(positions))
        assert code == 0 and counts['audio'] > 10 and counts['nonSilent'] > 5 and len(pictures)>5
        print("PASS real WebRTC audio, video, data channel and cleanup")
    finally:
        server.close()
        await peer.close()
        for t in drains:
            t.cancel()


if __name__ == '__main__':
    asyncio.run(main())
