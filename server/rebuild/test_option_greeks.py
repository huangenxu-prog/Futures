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
    assert not convert_records([record(underlying_symbol="CZCE.MA705")], {CODE:2000}, ROOT, "PUT")
    assert CODE in convert_records([record(underlying_symbol="CZCE.MA705"),record()], {CODE:2000}, ROOT, "PUT")
    assert not convert_records([record(delta=.5)], {CODE:2000}, ROOT, "PUT")

def test_inflight_coalesces_without_completed_cache():
    calls = []
    def loader(*args):
        calls.append(args)
        return {CODE:{"delta":-.5}}
    async def check():
        s = OptionGreeksService(None, asyncio.Lock(), loader)
        a,b = await asyncio.gather(s.get(ROOT,"PUT",[CODE]),s.get(ROOT,"PUT",[CODE]))
        assert a == b and len(calls) == 1
        assert await s.get(ROOT,"PUT",[CODE]) == a
        assert len(calls) == 2
    asyncio.run(check())


@pytest.mark.parametrize("side,strike,days,vol", [
    ("CALL", 1800, 15, .24), ("PUT", 1800, 15, .24),
    ("CALL", 2000, 45, .30), ("PUT", 2000, 45, .30),
    ("CALL", 2200, 120, .38), ("PUT", 2200, 120, .38),
])
@pytest.mark.parametrize("implied", [True, False])
def test_sdk_greeks_against_independent_price_derivatives(side, strike, days, vol, implied):
    """Actual pinned SDK computation and production conversion, no account/network."""
    import math
    from datetime import datetime, timedelta, timezone
    from types import SimpleNamespace
    from tqsdk import TqApi
    from inspect import signature

    spot = 2000.0
    t = days / 360.0
    # The production path omits r; verify the pinned SDK's native default.
    r = signature(TqApi.query_option_greeks).parameters["r"].default
    assert r == pytest.approx(0.025)
    code = ROOT + side[0] + str(strike)
    direction = 1 if side == "CALL" else -1

    # Independent scalar Black-Scholes price; not the SDK's Greek functions.
    def price(s=spot, v=vol, tau=t, rate=r):
        d1 = (math.log(s / strike) + (rate + v*v/2)*tau) / (v*math.sqrt(tau))
        d2 = d1 - v*math.sqrt(tau)
        def cdf(x):
            return (1 + math.erf(x/math.sqrt(2))) / 2
        return direction * (s*cdf(direction*d1) -
            strike*math.exp(-rate*tau)*cdf(direction*d2))

    h = .05
    e = 1e-5
    expected = {
        "delta": (price(s=spot+h)-price(s=spot-h))/(2*h),
        "gamma": (price(s=spot+h)-2*price()+price(s=spot-h))/(h*h),
        "theta": (price(tau=t-e)-price(tau=t+e))/(2*e*360),
        "vega": (price(v=vol+e)-price(v=vol-e))/(2*e*100),
        "rho": (price(rate=r+e)-price(rate=r-e))/(2*e*100),
    }
    stamp = datetime(2026,12,8,10,tzinfo=timezone(timedelta(hours=8)))
    class Quote(dict):
        __getattr__ = dict.__getitem__
    quote = Quote(
        instrument_id=code, instrument_name="fixture", ins_class="FUTURE_OPTION",
        underlying_symbol=ROOT, option_class=side, strike_price=float(strike),
        datetime=stamp.strftime("%Y-%m-%d %H:%M:%S.000000"),
        expire_datetime=(stamp+timedelta(days=days)).timestamp(),
        expire_rest_days=days, last_price=price(),
        underlying_quote=SimpleNamespace(last_price=spot))
    class OfflineAPI:
        def __init__(self):
            self._loop = asyncio.get_running_loop()
        def create_task(self, coro, **kwargs):
            return self._loop.create_task(coro)
        async def get_quote_list(self, symbols):
            assert symbols == [code]
            return [quote]
    async def compute():
        # Execute the real TqApi method and its real TqOptionGreeksDataFrame
        # on the synthetic quote. Only transport is substituted.
        frame = await TqApi.query_option_greeks(
            OfflineAPI(), [code], v=None if implied else [vol])
        return convert_records(frame.to_dict("records"), {code:float(strike)}, ROOT, side)
    actual = asyncio.run(compute())
    assert set(actual) == {code}
    for field, value in expected.items():
        assert actual[code][field] == pytest.approx(value, rel=2e-5, abs=2e-7), field

def test_greeks_no_arbitrary_contract_count_limit():
    # The SDK accepts a list of option codes. This is an offline gateway
    # admission test, not a promise about the free account's actual coverage.
    codes = [ROOT+"P"+str(1000+i*5) for i in range(513)]
    calls = []
    def loader(underlying, side, symbols):
        assert underlying == ROOT and side == "PUT"
        assert set(symbols) == set(codes) and len(symbols) == 513
        calls.append(symbols)
        return {symbol: {"delta": -.5} for symbol in symbols}
    async def check():
        service = OptionGreeksService(None, asyncio.Lock(), loader)
        result = await service.get(ROOT, "PUT", codes + [codes[0]])
        assert set(result["rows"]) == set(codes)
        assert len(calls) == 1
    asyncio.run(check())


@pytest.mark.parametrize("spot_ready", [True, False])
def test_worker_uses_one_official_quote_batch(monkeypatch, tmp_path, spot_ready):
    import time
    import tqsdk
    from types import SimpleNamespace
    from option_greeks import worker
    bad = ROOT + "P2100"
    expired = ROOT + "P2200"
    calls = []
    class Frame:
        def to_dict(self, mode):
            assert mode == "records"
            return [record()]
    class SDK:
        def __init__(self, **kwargs):
            calls.append("open")
        def get_quote_list(self, symbols):
            calls.append(("quotes", symbols))
            assert symbols == [ROOT, CODE, bad, expired]
            valid = dict(underlying_symbol=ROOT, option_class="PUT",
                         expired=False, datetime="fixture", last_price=20.,
                         strike_price=2000., expire_datetime=time.time()+86400)
            return [SimpleNamespace(last_price=2000. if spot_ready else float("nan"), datetime="fixture"),
                    SimpleNamespace(**valid),
                    SimpleNamespace(**dict(valid, underlying_symbol="CZCE.MA705", strike_price=2100.)),
                    SimpleNamespace(**dict(valid, expired=True, strike_price=2200.))]
        def query_option_greeks(self, symbols):
            calls.append(("greeks", symbols))
            assert symbols == [CODE]
            return Frame()
        def close(self):
            calls.append("close")
    monkeypatch.setattr(tqsdk, "TqApi", SDK)
    monkeypatch.setattr(tqsdk, "TqAuth", lambda *args: None)
    auth = tmp_path / "auth.json"
    auth.write_text('{"username":"fixture","password":"fixture"}')
    result = worker(auth, dict(underlying=ROOT, side="PUT", codes=[CODE, bad, expired]))
    expected = ["open", ("quotes", [ROOT, CODE, bad, expired])]
    if spot_ready:
        expected.append(("greeks", [CODE]))
        assert result[CODE] == dict(delta=-.5, gamma=.001, theta=-1., vega=1., rho=-2.)
    else:
        assert result == {}
    assert calls == expected + ["close"]


def test_greeks_inflight_separates_reused_delivery_identity():
    calls=[]
    def loader(*args):
        calls.append(args)
        return {CODE:{"delta":-.1*len(calls)}}
    async def check():
        service=OptionGreeksService(None,asyncio.Lock(),loader)
        first,second=await asyncio.gather(
            service.get(ROOT,"PUT",[CODE],delivery="2701"),
            service.get(ROOT,"PUT",[CODE],delivery="3701"))
        assert first!=second and len(calls)==2
        assert all(len(args)==3 for args in calls)
        assert await service.get(ROOT,"PUT",[CODE],delivery="2701")!=first
        assert await service.get(ROOT,"PUT",[CODE],delivery="3701")!=second
        assert len(calls)==4
    asyncio.run(check())
