"""Isolated TqKq acceptance entry point; reuse the production FastAPI app."""
import os
from pathlib import Path

from .production_trade import create_app


def app_factory():
    if os.environ.get("QIHUI_REBUILD_CLOUD_SIM") != "1":
        raise ValueError("isolated cloud simulation must be enabled explicitly")
    path = Path(os.environ["QIHUI_REBUILD_TRADE_STATE"]).resolve()
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    return create_app(os.environ["QIHUI_TRADE_PILOT_KEY"], path / "sim-order-intents.db",
                      audit_path=path / "sim-audit.jsonl", auto_login=False)
