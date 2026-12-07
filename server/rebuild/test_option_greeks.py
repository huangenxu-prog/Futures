import asyncio
import pytest
from option_greeks import convert_records, OptionGreeksService

CODE = "CZCE.MA701P2000"
ROOT = "CZCE.MA701"

def record(**changes):
    r = dict(instrument_id=CODE, underlying_symbol=ROOT, option_class="PUT",
             strike_price=2000, delta=-0.5, gamma=0.001, theta=-360,
             vega=100, rho=-200)
    r.update(changes)
    return r

def test_model_units_and_missing():
    result = convert_records([record(gamma=float("nan"))], {CODE:2000}, ROOT, "PUT")
    assert result[CODE] == dict(delta=-.5, gamma=None, theta=-1, vega=1, rho=-2)

def test_identity_and_direction():
    with pytest.raises(ValueError):
        convert_records([record(underlying_symbol="CZCE.MA705")], {CODE:2000}, ROOT, "PUT")
    assert not convert_records([record(delta=.5)], {CODE:2000}, ROOT, "PUT")

def test_cache_coalesces():
    calls = []
    def loader(*args):
        calls.append(args)
        return {CODE:{"delta":-.5}}
    async def check():
        s = OptionGreeksService(None, asyncio.Lock(), loader)
        a,b = await asyncio.gather(s.get(ROOT,"PUT",[CODE]),s.get(ROOT,"PUT",[CODE]))
        assert a == b and await s.get(ROOT,"PUT",[CODE]) == a
        assert len(calls) == 1
    asyncio.run(check())
