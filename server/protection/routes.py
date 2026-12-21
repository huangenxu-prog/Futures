"""Authenticated gateway API. Disabled unless an explicit adapter is injected."""
from typing import Literal
from fastapi import Header, HTTPException
from pydantic import BaseModel, StrictBool, StrictInt, StrictStr


class ProtectionDraft(BaseModel, extra="forbid"):
    symbol: StrictStr
    side: Literal["long","short"]
    lots: StrictInt
    offset: Literal["CLOSE","CLOSETODAY"]
    stop: StrictStr | None = None
    target: StrictStr | None = None
    stop_one_tick: StrictBool = False
    confirmed: StrictBool


def register_protection_routes(app, authenticate_session, adapter):
    # Adapters require an explicit composition boundary; no environment default enables it.
    prefix = "/v1/trade/protection"

    @app.get(prefix + "/capability")
    def capability(authorization: str = Header(default="")):
        s = authenticate_session(authorization)
        return {"available": adapter is not None and adapter.ready(s) is True,
                "mode": "one_shot_fixed_limit_v1"}

    def active(authorization):
        s = authenticate_session(authorization)
        if adapter is None or adapter.ready(s) is not True:
            raise HTTPException(503,"protection_unavailable")
        return s

    @app.post(prefix + "/arm")
    def arm(draft: ProtectionDraft, authorization: str = Header(default="")):
        s = active(authorization)
        if draft.confirmed is not True:
            raise HTTPException(409,"protection_requires_confirmation")
        # Server derives tick and authorized capacity on its serialized owner path.
        # Body cannot supply prices other than the user-configured triggers.
        try:
            status = adapter.arm_from_owner(s,draft.model_dump(exclude={"confirmed"}))
        except ValueError:
            raise HTTPException(409,"protection_rule_rejected")
        return status

    @app.get(prefix + "/current")
    def current(symbol: str, side: Literal["long","short"], authorization: str = Header(default="")):
        s = active(authorization)
        return {"rule": adapter.current(s,symbol,side)}

    @app.get(prefix + "/{rule_id}")
    def read(rule_id: str, authorization: str = Header(default="")):
        s = active(authorization)
        status = adapter.read(s,rule_id)
        if status is None:
            raise HTTPException(404)
        return status

    @app.post(prefix + "/{rule_id}/disarm")
    def disarm(rule_id: str, authorization: str = Header(default="")):
        s = active(authorization)
        if adapter.disarm_from_owner(s,rule_id) is not True:
            # Disarming never cancels an order already sent.
            raise HTTPException(409,"protection_not_armed")
        return {"id":rule_id,"state":"disarmed"}
