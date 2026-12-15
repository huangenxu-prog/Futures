"""Exercise production middleware with ASGI events; no SDK/account needed."""
import asyncio
import json
import random
import sys
import time
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "server/rebuild"))
from sse_gzip import CandleSSEGzip

rng = random.Random(616)
rows = []
for i in range(3000):
    p = 9000 + rng.randrange(-180, 180)
    rows.append(dict(time=1797345900 + i*900, open=float(p), high=float(p+5), low=float(p-5), close=float(p+1), volume=rng.randrange(100, 50000), openInterest=rng.randrange(100000, 200000), closeInterest=rng.randrange(100000, 200000)))
def event(data):
    return b"data: " + json.dumps(data, separators=(",", ":")).encode() + b"\n\n"
events = [event(dict(symbol="DCE.p2705", period=900, bars=rows))]
events += [event(dict(symbol="DCE.p2705", period=900, bar=row)) for row in rows[-100:]]
events += [b": ping\n\n"]

async def test(path, accept, status=200, typ=b"text/event-stream", existing=None, expect=False):
    sent = []
    headers = [(b"content-type", typ)]
    if existing:
        headers.append((b"content-encoding", existing))
    async def app(scope, receive, send):
        await send(dict(type="http.response.start", status=status, headers=headers))
        for chunk in events:
            await send(dict(type="http.response.body", body=chunk, more_body=True))
        await send(dict(type="http.response.body", body=b"", more_body=False))
    async def send(message):
        sent.append(message)
    async def receive():
        raise AssertionError("unexpected receive")
    await CandleSSEGzip(app)(dict(type="http", path=path, headers=[(b"accept-encoding", accept)]), receive, send)
    out_headers = dict(sent[0]["headers"])
    assert out_headers.get(b"content-encoding") == (b"gzip" if expect else existing)
    if expect:
        decoder = zlib.decompressobj(31)
        for original, msg in zip(events, sent[1:-1]):
            assert decoder.decompress(msg["body"]) == original, "event not independently available"
        assert decoder.decompress(sent[-1]["body"]) == b""
        assert decoder.eof
        print("CANDLE_SSE_GZIP_OK", "initial_raw", len(events[0]), "initial_gzip", len(sent[1]["body"]))
    else:
        assert [x["body"] for x in sent[1:-1]] == events

async def main():
    route = "/v1/stream/klines"
    await test(route, b"gzip", expect=True)
    await test(route, b"gzip;q=0, identity")
    await test(route, b"identity")
    await test(route, b"gzip;q=0.8", expect=True)
    await test("/v1/stream/quotes", b"gzip")
    await test(route, b"gzip", status=503)
    await test(route, b"gzip", typ=b"application/json")
    await test(route, b"gzip", existing=b"br")
    print("CANDLE_SSE_GZIP_SCOPE_AND_FLUSH_OK")
if __name__ == "__main__":
    asyncio.run(main())
