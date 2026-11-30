import importlib
from pathlib import Path

import pytest


def test_staging_uses_production_app_with_isolated_configuration(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(Path(__file__).resolve().parents[2]))
    sim = importlib.import_module("server.rebuild.ios_sim")
    production = importlib.import_module("server.rebuild.production_trade")
    assert sim.create_app is production.create_app
    calls = []
    def factory(*args, **kwargs):
        calls.append((args, kwargs))
        return "shared-app"
    monkeypatch.setattr(sim, "create_app", factory)
    monkeypatch.setenv("QIHUI_REBUILD_CLOUD_SIM", "0")
    monkeypatch.setenv("QIHUI_REBUILD_TRADE_STATE", str(tmp_path/"staging"))
    monkeypatch.setenv("QIHUI_TRADE_PILOT_KEY", "a"*32)
    monkeypatch.setenv("QIHUI_TRADE_AUTO_LOGIN", "1")
    with pytest.raises(ValueError):
        sim.app_factory()
    assert not calls
    monkeypatch.setenv("QIHUI_REBUILD_CLOUD_SIM", "1")
    assert sim.app_factory() == "shared-app"
    state = tmp_path/"staging"
    assert state.is_dir()
    assert calls == [(("a"*32, state/"sim-order-intents.db"),
                     dict(audit_path=state/"sim-audit.jsonl", auto_login=False))]
