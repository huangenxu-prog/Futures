"""Owner-only opaque backup storage; no market or trading dependencies."""
import hashlib
import hmac
import os
import tempfile
from pathlib import Path
from threading import Lock
from fastapi import FastAPI, HTTPException, Request, Response

MAX_BYTES = 16 * 1024 * 1024  # Personal preferences and drawings only; bounded upload.
MAGIC = b'QHC1'


def make_app(directory: Path, token: str) -> FastAPI:
    if len(token) != 64 or any(c not in '0123456789abcdef' for c in token):
        raise ValueError('configure a 256-bit derived owner backup token')
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    latest = directory / 'latest.qhc'
    previous = directory / 'previous.qhc'
    lock = Lock()
    api = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)

    def authenticate(request: Request):
        if not hmac.compare_digest(request.headers.get('authorization', '').encode(), ('Bearer ' + token).encode()):
            raise HTTPException(401, 'Unauthorized')

    def etag(data: bytes) -> str:
        return '"' + hashlib.sha256(data).hexdigest() + '"'

    def read():
        return latest.read_bytes() if latest.exists() else None

    def atomic(path: Path, data: bytes):
        fd, tmp = tempfile.mkstemp(dir=directory)
        try:
            with os.fdopen(fd, 'wb') as stream:
                stream.write(data)
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(tmp, path)
        finally:
            if os.path.exists(tmp):
                os.unlink(tmp)

    @api.get('/v1/personal-config')
    def download(request: Request):
        authenticate(request)
        with lock:
            data = read()
        if data is None:
            raise HTTPException(404, 'No backup')
        return Response(data, media_type='application/octet-stream', headers={'ETag': etag(data), 'Cache-Control': 'no-store'})

    @api.put('/v1/personal-config')
    async def upload(request: Request):
        authenticate(request)
        body = bytearray()
        async for chunk in request.stream():
            if len(body) + len(chunk) > MAX_BYTES:
                raise HTTPException(413, 'Backup too large')
            body.extend(chunk)
        data = bytes(body)
        if len(data) < 32 or not data.startswith(MAGIC):
            raise HTTPException(400, 'Expected encrypted backup')
        with lock:
            current = read()
            if current is None:
                if request.headers.get('if-none-match') != '*':
                    raise HTTPException(412, 'Backup changed')
            elif request.headers.get('if-match') != etag(current):
                raise HTTPException(412, 'Restore the existing backup first')
            if current is not None:
                atomic(previous, current)
            atomic(latest, data)
        return Response(status_code=200, headers={'ETag': etag(data), 'Cache-Control': 'no-store'})
    return api


def create_app():
    return make_app(Path(os.environ['QIHUI_CONFIG_DIR']), os.environ['QIHUI_CONFIG_TOKEN'])
