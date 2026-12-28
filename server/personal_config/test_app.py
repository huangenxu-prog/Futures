from pathlib import Path
from tempfile import TemporaryDirectory
from fastapi.testclient import TestClient
from app import make_app


def test_backup():
    with TemporaryDirectory() as d:
        p = Path(d)
        token = 'a' * 64
        c = TestClient(make_app(p, token))
        h = {'Authorization': 'Bearer ' + token}
        url = '/v1/personal-config'
        a = b'QHC1' + bytes(range(40))
        b = b'QHC1' + bytes(range(1, 41))
        assert c.get(url).status_code == 401
        assert c.get(url, headers=h).status_code == 404
        assert c.put(url, headers={**h, 'If-None-Match': '*'}, content=b'plaintext').status_code == 400
        assert c.put(url, headers=h, content=a).status_code == 412
        r = c.put(url, headers={**h, 'If-None-Match': '*'}, content=a)
        assert r.status_code == 200
        old = r.headers['etag']
        assert c.get(url, headers=h).content == a
        assert c.put(url, headers={**h, 'If-None-Match': '*'}, content=b).status_code == 412
        assert c.put(url, headers={**h, 'If-Match': old}, content=b).status_code == 200
        assert c.put(url, headers={**h, 'If-Match': old}, content=a).status_code == 412
        assert c.get(url, headers=h).content == b
        assert (p/'previous.qhc').read_bytes() == a
        assert (p/'latest.qhc').stat().st_mode & 0o777 == 0o600
        assert c.get(url, headers={'Authorization': 'Bearer ' + 'b'*64}).status_code == 401
        assert c.put(url, headers=h, content=b'QHC1'+b'x'*(16*1024*1024)).status_code == 413
