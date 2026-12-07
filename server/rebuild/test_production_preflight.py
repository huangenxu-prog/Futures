"""Offline tests: no access to production services or credentials."""
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from server.rebuild.ops import production_preflight as preflight

def test_proxy_inventory_only_exposes_literal_allowed_directives():
    config = """
    proxy_read_timeout 60s;
    proxy_read_timeout 135s; # fixture
    proxy_read_timeout 60s;
    proxy_connect_timeout 5s;
    client_max_body_size 32m;
    proxy_buffering off;
    proxy_set_header X-Qihui-Access fixture-secret;
    proxy_pass https://private.invalid;
    proxy_send_timeout $secret;
    # client_body_timeout 90s;
    """
    assert preflight.proxy_directives(config) == {
        "proxy_read_timeout": ["135s","60s"],
        "proxy_connect_timeout": ["5s"],
        "client_max_body_size": ["32m"],
        "proxy_buffering": ["off"],
    }

def test_relative_app_dir_uses_service_cwd(tmp_path):
    assert preflight.app_root(tmp_path,"server/rebuild") == tmp_path/"server/rebuild"
    assert preflight.app_root(tmp_path,None) == tmp_path

def test_health_never_follows_redirect_with_private_key():
    calls=[]
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            calls.append(self.path)
            self.send_response(302)
            self.send_header("Location","/redirect-target")
            self.end_headers()
        def log_message(self,*args):
            pass
    server=ThreadingHTTPServer(("127.0.0.1",0),Handler)
    worker=threading.Thread(target=server.serve_forever,daemon=True)
    worker.start()
    try:
        result=preflight.health(server.server_port,"/health","X-Qihui-Access",b"fixture")
        assert result=={"http_status":302}
        assert calls==["/health"]
    finally:
        server.shutdown()
        worker.join()
        server.server_close()


def test_staging_verifies_all_files_and_rejects_drift(tmp_path):
    import hashlib
    import pytest
    from server.rebuild.ops.verify_staging import MARKET,TRADE,REQUIREMENTS,verify
    def group(paths):
        result={}
        for name in paths:
            path=tmp_path/name
            path.parent.mkdir(parents=True,exist_ok=True)
            data=name.encode()
            path.write_bytes(data)
            result[name]=hashlib.sha1(("blob "+str(len(data))+"\0").encode()+data).hexdigest()
        return result
    manifest={"source_commit":"fixture","groups":{"market":group(MARKET),"trade":group(TRADE)},
              "requirements":group(REQUIREMENTS)}
    result=verify(tmp_path,manifest)
    assert result["ok"] and result["files"]==result["verified"]==17
    name="server/rebuild/market.py"
    path=tmp_path/name
    path.write_text("changed")
    assert verify(tmp_path,manifest)["issues"]==[{"path":name,"status":"hash_mismatch"}]
    path.unlink()
    path.symlink_to(tmp_path/"server/rebuild/quotes.py")
    assert verify(tmp_path,manifest)["issues"]==[{"path":name,"status":"missing_or_symlink"}]
    manifest["groups"]["market"].pop(name)
    with pytest.raises(ValueError,match="incomplete dependency"):
        verify(tmp_path,manifest)
