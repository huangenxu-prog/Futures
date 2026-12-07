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
