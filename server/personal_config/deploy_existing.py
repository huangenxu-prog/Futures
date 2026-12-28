"""Personal backup activation for the already staged Tencent Cloud service.
Uses the existing private trade gateway secret; never prints or changes it.
Only the new unit and exact HTTPS backup route are changed. No trade orders.
"""
import hashlib
import os
import pathlib
import re
import shutil
import subprocess as sp
import time
import urllib.error
import urllib.request

P = pathlib.Path


def run(*args):
    return sp.check_output(args, text=True).strip()


def call(*args):
    sp.run(args, check=True)


def pid(name):
    return run('systemctl', 'show', name, '-p', 'MainPID', '--value')


def get_status(url, token=None):
    headers = {'Authorization': 'Bearer ' + token} if token else {}
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=2) as r:
            return r.status
    except urllib.error.HTTPError as err:
        return err.code
    except OSError:
        return 0


def main():
    assert os.geteuid() == 0, 'RUN_AS_ROOT'
    units = ('qihui-rebuild-market.service', 'qihui-trade.service')
    before = {u: pid(u) for u in units}
    assert all(int(v) > 0 for v in before.values()), 'EXISTING_SERVICE_NOT_ACTIVE'
    assert not run('ss', '-H', '-ltn', '( sport = :8767 )'), 'PORT_8767_OCCUPIED'
    proc = P('/proc', before[units[1]], 'environ').read_bytes()
    e = dict(p.split(b'=', 1) for p in proc.split(b'\0') if b'=' in p)
    existing = e[b'QIHUI_TRADE_ACCESS_KEY']
    assert len(existing) >= 32 and all(33 <= x <= 126 for x in existing), 'EXISTING_KEY_FORMAT'
    token = hashlib.sha256(b'qihui-config-authorization-v1:' + existing).hexdigest()
    del e, proc, existing
    app = P('/opt/qihui-personal-config')
    data = (app / 'app.py').read_bytes()
    assert hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest() == 'ba6d78fca2f5359b2685e4111a62c770d4c87188', 'STAGED_SOURCE_MISMATCH'
    python = str(app / 'venv/bin/python')
    call(python, '-c', 'import fastapi, uvicorn')
    call('id', '-u', 'qihui-config')
    conf = P('/etc/nginx/sites-enabled/qihui-ip').resolve(strict=True)
    original = conf.read_text()
    assert 'listen 443 ssl http2 default_server' in original
    assert '/v1/personal-config' not in original, 'EXISTING_ROUTE'
    pattern = r'(?m)^([ \t]*)location\s+\^~\s+/v1/trade/\s*\{'
    assert len(re.findall(pattern, original)) == 1, 'ROUTE_AMBIGUOUS'
    unit = P('/etc/systemd/system/qihui-personal-config.service')
    env = P('/etc/qihui-personal-config.env')
    store = P('/var/lib/qihui-personal-config')
    assert not unit.exists() and not env.exists(), 'ALREADY_CONFIGURED'
    assert not (store / 'latest.qhc').exists(), 'EXISTING_BACKUP_NOT_MODIFIED'
    call('install', '-d', '-m', '0700', '-o', 'qihui-config', '-g', 'qihui-config', str(store))
    backup = P('/var/backups/qihui-config-'+str(time.time_ns()))
    backup.mkdir(mode=0o700)
    shutil.copy2(conf, backup / 'qihui-ip.original')
    route = '''    location = /v1/personal-config {
        client_max_body_size 16m;
        proxy_pass http://127.0.0.1:8767;
        proxy_set_header Authorization $http_authorization;
        proxy_set_header If-Match $http_if_match;
        proxy_set_header If-None-Match $http_if_none_match;
    }
'''
    changed = False
    try:
        fd = os.open(env, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, 'w') as f:
            f.write('QIHUI_CONFIG_TOKEN='+token+'\nQIHUI_CONFIG_DIR='+str(store)+'\n')
        unit.write_text(f'''[Unit]
Description=Qihui encrypted personal configuration sync
After=network.target
[Service]
User=qihui-config
Group=qihui-config
WorkingDirectory={app}
EnvironmentFile={env}
ExecStart={python} -m uvicorn app:create_app --factory --host 127.0.0.1 --port 8767 --workers 1 --no-access-log
Restart=on-failure
[Install]
WantedBy=multi-user.target
''')
        call('systemctl', 'daemon-reload')
        call('systemctl', 'enable', '--now', unit.name)
        for _ in range(30):
            if get_status('http://127.0.0.1:8767/v1/personal-config') == 401:
                break
            time.sleep(.5)
        else:
            raise RuntimeError('SERVICE_NOT_READY')
        assert get_status('http://127.0.0.1:8767/v1/personal-config', token) == 404, 'AUTH_FAILED'
        conf.write_text(re.sub(pattern, lambda m: route + m.group(0), original, count=1))
        changed = True
        call('nginx', '-t')
        call('systemctl', 'reload', 'nginx')
        # Reload is asynchronous; check the exact real app IP/Host, no proxy.
        status = ''
        for _ in range(20):
            try:
                status = run('curl', '-ksS', '--noproxy', '*', '--resolve', '43.143.5.184:443:127.0.0.1', '--max-time', '3', '-o', '/dev/null', '-w', '%{http_code}', 'https://43.143.5.184/v1/personal-config')
                if status == '401': break
            except sp.CalledProcessError:
                status = 'connection_error'
            time.sleep(1)
        else:
            raise RuntimeError('HTTPS_ROUTE_FAILED '+status)
        assert {u:pid(u) for u in units} == before, 'EXISTING_SERVICE_PID_CHANGED'
        print('QIHUI_CONFIG_SYNC_OK; MARKET_AND_TRADE_UNCHANGED')
    except Exception:
        if changed:
            shutil.copy2(backup / 'qihui-ip.original', conf)
            call('nginx', '-t')
            call('systemctl', 'reload', 'nginx')
        sp.run(['systemctl', 'disable', '--now', unit.name], check=False)
        unit.unlink(missing_ok=True)
        env.unlink(missing_ok=True)
        sp.run(['systemctl', 'daemon-reload'], check=False)
        raise

if __name__ == '__main__':
    main()
