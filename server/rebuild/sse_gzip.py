"""Opt-in HTTP gzip for candle SSE only; no changes to event serialization."""
import zlib

def accepts_gzip(headers):
    # Require explicit opt-in. Legacy identity requests remain untouched.
    qualities = []
    for name, value in headers:
        if name.lower() != b"accept-encoding":
            continue
        for item in value.decode("latin1").split(","):
            coding, *params = item.strip().lower().split(";")
            if coding.strip() != "gzip":
                continue
            q = 1.0
            for param in params:
                key, sep, val = param.strip().partition("=")
                if key.strip() == "q":
                    try:
                        q = float(val) if sep else 0.0
                    except ValueError:
                        q = 0.0
            qualities.append(0 < q <= 1)
    return bool(qualities) and all(qualities)

class CandleSSEGzip:
    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http" or scope.get("path") != "/v1/stream/klines":
            await self.app(scope, receive, send)
            return
        eligible = accepts_gzip(scope.get("headers", ()))
        compressor = None

        async def wrapped(message):
            nonlocal compressor
            if message["type"] == "http.response.start":
                headers = list(message.get("headers", ()))
                sse = message["status"] == 200 and any(
                    k.lower() == b"content-type" and v.lower().split(b";", 1)[0].strip() == b"text/event-stream"
                    for k, v in headers
                )
                if sse:
                    # Include Vary even for identity responses.
                    headers.append((b"vary", b"Accept-Encoding"))
                    if eligible and not any(k.lower() == b"content-encoding" for k, _ in headers):
                        compressor = zlib.compressobj(1, zlib.DEFLATED, 31)
                        headers = [(k, v) for k, v in headers if k.lower() != b"content-length"]
                        headers.append((b"content-encoding", b"gzip"))
                    message = dict(message, headers=headers)
            elif message["type"] == "http.response.body" and compressor is not None:
                body = message.get("body", b"")
                more = message.get("more_body", False)
                # Flush each nonempty ASGI body, including native SSE pings.
                # No background task, queue, batching or timer is introduced.
                output = compressor.compress(body)
                if not more:
                    output += compressor.flush(zlib.Z_FINISH)
                elif body:
                    output += compressor.flush(zlib.Z_SYNC_FLUSH)
                message = dict(message, body=output)
            await send(message)

        await self.app(scope, receive, wrapped)
