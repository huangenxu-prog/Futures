"""Paper desk only: simulated fills and balances, no broker order transport."""
import copy,json,math,os,threading,time,uuid
from pathlib import Path
from decimal import Decimal

BRT="brt-turn-v1"
EXIT_RULE="stop-target-or-reverse-v1"
DIRECTIONS=("both","long","short")
EXIT_MODES=("fixed","exit_only","reverse")

def permits_opening(plan,side):
    direction=plan.get("direction","both")
    return side in ("long","short") and (direction=="both" or direction==side)
MAX_CONTRACTS=10
PERIODS={60,300,900,1800,3600}
DEFAULT_SPECS={"DCE.v2705":{"tick":1,"multiplier":5}}
class Error(ValueError): pass

def amount(x): return float(Decimal(str(x)).quantize(Decimal("0.01")))

class Desk:
    def __init__(self,path,specs=None,clock=None,resolve=None):
        self.path=Path(path); self.lock=threading.RLock(); self.clock=clock or time.time
        self.specs=dict(DEFAULT_SPECS if specs is None else specs); self.resolve=resolve; self.last={}; self.quotes={}; self.seen={}
        self.data=dict(status="stopped",active_strategy_id=None,plans=[],pending={},started_contracts=[],paused_contracts=[],terminated_plans={},positions=[],fills=[])
        if self.path.exists():
            self.data=json.loads(self.path.read_text())
            self.specs.update(self.data.get("contract_specs",{}))
            self.data.setdefault("started_contracts", sorted(self.enabled_symbols()) if self.data["status"] in ("running","paused") else [])
            self.data.setdefault("paused_contracts",[])
            self.data.setdefault("terminated_plans",{})
            for plan in self.data["plans"]+self.data["positions"]+list(self.data["terminated_plans"].values()):
                plan.setdefault("direction","both")
                plan.setdefault("exit_mode","reverse")
            if self.data["status"]!="stopped" or self.data["pending"]:
                self.data["status"]="paused"; self.data["paused_contracts"]=list(self.data["started_contracts"]); self.data["pending"]={}; self.save()

    def save(self):
        self.path.parent.mkdir(parents=True,exist_ok=True)
        tmp=self.path.with_name(self.path.name+".tmp")
        with os.fdopen(os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_TRUNC,0o600),"w") as f:
            json.dump(self.data,f,ensure_ascii=False,allow_nan=False); f.flush(); os.fsync(f.fileno())
        os.replace(tmp,self.path)

    def state(self):
        with self.lock:
            d=copy.deepcopy(self.data); d.pop("pending",None); d.pop("contract_specs",None)
            d["terminated_plans"]=sorted(d["terminated_plans"].values(),key=lambda p:(-p["terminated_at"],p["symbol"]))
            closes=[f for f in d["fills"] if f["pnl"] is not None]
            market="ready" if any(self.clock()-ts<45 for ts in self.last.values()) else ("stale" if self.last else "offline")
            d.update(exit_rule=EXIT_RULE,supported_directions=list(DIRECTIONS),supported_exit_modes=list(EXIT_MODES),market_status=market,awaiting_market=d["status"]=="running" and market!="ready",net_pnl=amount(sum(f["pnl"] for f in closes)),fees=amount(sum(f["fee"] for f in d["fills"])),wins=sum(f["pnl"]>0 for f in closes),closed=len(closes))
            d["fills"]=d["fills"][-200:][::-1]
            return d

    def closed_trades(self,symbol=None,before=None):
        with self.lock:
            fills=self.data["fills"]
            symbols=sorted({f["symbol"] for f in fills if f["pnl"] is not None})
            selected=symbol or next((f["symbol"] for f in reversed(fills) if f["pnl"] is not None),None)
            end=min(before,len(fills)) if before is not None else len(fills)
            rows=[];indices=[]
            for i in range(end-1,-1,-1):
                fill=fills[i]
                if fill["pnl"] is None or fill["symbol"]!=selected:continue
                rows.append(dict(fill));indices.append(i)
                if len(rows)>50:break
            return {"symbols":symbols,"symbol":selected,"trades":rows[:50],"next_before":indices[49] if len(rows)>50 else None}

    def enabled_symbols(self):
        return {p["symbol"] for p in self.data["plans"] if p["enabled"]}

    def watch_plans(self):
        with self.lock:
            active=set(self.data["started_contracts"])
            old={p["symbol"]:p for p in self.data["positions"]}
            for p in self.data["plans"]:
                if p["symbol"] in active and p["enabled"]:old.setdefault(p["symbol"],p)
            return [dict(p) for p in old.values()]

    def parse_plan(self,p):
        if not isinstance(p,dict):raise Error("参数格式不正确")
        sym=p.get("symbol");period=p.get("period");fee=p.get("fee_per_side");sid=p.get("strategy_id")
        if not isinstance(sym,str):raise Error("合约无效")
        if type(period) is not int or period not in PERIODS or sid!=BRT:raise Error("不支持的周期或策略版本")
        if type(fee) not in (int,float) or not 0<=fee<=1000 or amount(fee)!=fee:raise Error("手续费无效")
        for k,lo,hi in [("stop_ticks",1,1000),("target_ticks",1,1000),("lots",1,1000)]:
            if type(p.get(k)) is not int or not lo<=p[k]<=hi:raise Error("止损、止盈或手数无效")
        if type(p.get("enabled")) is not bool:raise Error("启用状态无效")
        entry={k:p[k] for k in ("symbol","period","strategy_id","stop_ticks","target_ticks","fee_per_side","lots","enabled")}
        direction=p.get("direction","both")
        if direction not in DIRECTIONS:raise Error("交易方向必须是双向、只做多或只做空")
        entry["direction"]=direction
        mode=p.get("exit_mode","reverse")
        if mode not in EXIT_MODES:raise Error("退出模式无效")
        entry["exit_mode"]=mode
        entry["strategy_name"]="BRT 转向"
        return entry

    def plan(self,p):
        return self.plan_batch([p])

    def official_spec(self,symbol):
        spec=self.resolve(symbol) if self.resolve else self.specs.get(symbol)
        if not spec:raise Error("未取得该合约的真实行情规格")
        return dict(spec)

    def plan_batch(self,plans):
        if not isinstance(plans,list) or not 1<=len(plans)<=MAX_CONTRACTS:raise Error(f"请选择 1 至 {MAX_CONTRACTS} 个合约")
        entries=[self.parse_plan(p) for p in plans]
        syms={x["symbol"] for x in entries}
        if len(syms)!=len(entries):raise Error("合约重复")
        with self.lock:
            if self.data["status"]!="stopped":raise Error("请先终止正在运行的方案，再修改列表")
        # Read-only catalogue I/O never holds the trading-state lock.
        fresh={p["symbol"]:self.official_spec(p["symbol"]) for p in entries if p["enabled"]}
        with self.lock:
            if self.data["status"]!="stopped":raise Error("请先终止正在运行的方案，再修改列表")
            for p in entries:
                if not p["enabled"] and not any(x["symbol"]==p["symbol"] for x in self.data["plans"]):
                    raise Error("不存在这个运行合约")
            updated=[x for x in self.data["plans"] if x["symbol"] not in syms]+[x for x in entries if x["enabled"]]
            if len(updated)>MAX_CONTRACTS:raise Error(f"最多同时运行 {MAX_CONTRACTS} 个合约，请先移除不用的合约")
            for pos in self.data["positions"]:
                sym=pos["symbol"]
                if sym in fresh and fresh[sym]!=self.specs.get(sym):raise Error("先处理旧仓，再更新合约规格")
            self.specs.update(fresh)
            referenced={x["symbol"] for x in updated+self.data["positions"]}
            self.data["contract_specs"]={k:self.specs[k] for k in referenced if k in self.specs}
            self.data["plans"]=updated
            self.data["active_strategy_id"]=BRT if updated else None
            self.save()
            return self.state()

    def verify_start(self):
        if self.resolve is None:return
        with self.lock:
            symbols={p["symbol"] for p in self.data["plans"] if p["enabled"]}
            snapshot={symbol:dict(self.specs.get(symbol,{})) for symbol in symbols}
        for symbol,spec in snapshot.items():
            if self.official_spec(symbol)!=spec:raise Error("合约规格已变化，请重新带入该合约")
        return snapshot

    def action(self,verb):
        checked=self.verify_start() if verb=="start" else None
        with self.lock:
            if verb=="start":
                plans=[p for p in self.data["plans"] if p["enabled"]]
                if checked is not None and checked!={p["symbol"]:self.specs.get(p["symbol"],{}) for p in plans}:raise Error("运行列表已变更，请重试")
                if not plans:raise Error("请先加入已启用策略的回测参数")
                if any(p["manual"] and p["symbol"] in {x["symbol"] for x in plans} for p in self.data["positions"]):raise Error("请先手动处理相同合约的旧仓")
                if self.data["status"]=="stopped":self.seen.clear()
                self.data["status"]="running"
                self.data["started_contracts"]=sorted(p["symbol"] for p in plans)
                self.data["paused_contracts"]=[]
            elif verb=="pause":
                if self.data["status"]=="running":
                    self.data["paused_contracts"]=list(self.data["started_contracts"])
                    self.data["status"]="paused"
            elif verb=="terminate":
                self.data["pending"].clear()
                self.data["started_contracts"]=[]
                self.data["paused_contracts"]=[]
                for p in self.data["positions"]:p["manual"]=True
                self.data["status"]="stopped"
            else:raise Error("未知操作")
            self.save();return self.state()

    def remove_contract(self,symbol):
        if not isinstance(symbol,str):raise Error("合约无效")
        with self.lock:
            if symbol in self.data["started_contracts"]:raise Error("此合约正在运行，请先终止")
            self.data["plans"]=[p for p in self.data["plans"] if p["symbol"]!=symbol]
            self.save()
            return self.state()

    def start_contract(self,p):
        plan=self.parse_plan(p)
        symbol=plan["symbol"]
        if not plan["enabled"]:raise Error("未启用的方案不能启动")
        spec=self.official_spec(symbol)
        with self.lock:
            active=set(self.data["started_contracts"])
            if symbol in active:raise Error("合约已启动，请用此合约的继续按钮")
            if any(x["symbol"]==symbol for x in self.data["positions"]):raise Error("请先手动处理相同合约的旧仓")
            plans=[x for x in self.data["plans"] if x["symbol"]!=symbol]+[plan]
            if len(plans)>MAX_CONTRACTS:raise Error(f"最多配置 {MAX_CONTRACTS} 个合约，请先移除不用的合约")
            self.specs[symbol]=spec
            saved=self.data.setdefault("contract_specs",{})
            saved[symbol]=spec
            self.data["plans"]=plans
            self.data["terminated_plans"].pop(symbol,None)
            self.data["started_contracts"]=sorted(active|{symbol})
            self.last.pop(symbol,None);self.quotes.pop(symbol,None);self.seen.pop(symbol,None)
            self.data["active_strategy_id"]=BRT;self.data["status"]="running"
            self.save()
            return self.state()

    def pause_contract(self,symbol,pause):
        if not isinstance(symbol,str):raise Error("合约无效")
        def check():
            enabled=set(self.data["started_contracts"])
            if symbol not in enabled:
                raise Error("此合约已不在运行列表")
            return enabled
        if not pause:
            with self.lock:
                check()
                original=dict(self.specs.get(symbol,{}))
            if self.official_spec(symbol)!=original:raise Error("合约规格已变化，不能继续")
        with self.lock:
            enabled=check()
            paused=set(self.data["paused_contracts"])
            if pause:paused.add(symbol)
            else:
                if self.specs.get(symbol)!=original:raise Error("运行列表已变更，请重试")
                paused.discard(symbol)
            self.data["paused_contracts"]=sorted(paused)
            self.data["status"]="paused" if enabled<=paused else "running"
            self.save()
            return self.state()

    def terminate_contract(self,symbol):
        if not isinstance(symbol,str):raise Error("合约无效")
        with self.lock:
            if self.data["status"] not in ("running","paused"):raise Error("策略未在运行")
            active=next((p for p in self.data["plans"] if p["symbol"]==symbol),None)
            if active is None or symbol not in self.data["started_contracts"]:
                raise Error("此合约已不在运行列表")
            self.data["terminated_plans"][symbol]=dict(active,terminated_at=int(self.clock()))
            self.data["pending"].pop(symbol,None)
            for position in self.data["positions"]:
                if position["symbol"]==symbol:position["manual"]=True
            self.data["plans"]=[p for p in self.data["plans"] if p["symbol"]!=symbol]
            paused=set(self.data["paused_contracts"])-{symbol}
            self.data["paused_contracts"]=sorted(paused)
            enabled=set(self.data["started_contracts"])-{symbol}
            self.data["started_contracts"]=sorted(enabled)
            if not enabled:
                self.data["active_strategy_id"]=None;self.data["status"]="stopped"
            else:self.data["status"]="paused" if enabled<=paused else "running"
            self.save()
            return self.state()

    def _fill(self,p,kind,price,pnl=None):
        self.data["fills"].append(dict(id=uuid.uuid4().hex,symbol=p["symbol"],kind=kind,price=price,lots=p["lots"],fee=amount(p["fee_per_side"]*p["lots"]),pnl=pnl,time=int(self.clock())))

    def _close(self,p,kind,price):
        spec=self.specs[p["symbol"]];direction=1 if p["side"]=="long" else -1
        pnl=amount((Decimal(str(price))-Decimal(str(p["entry_price"])))*direction*spec["multiplier"]*p["lots"]-2*Decimal(str(amount(p["fee_per_side"]*p["lots"]))))
        self._fill(p,kind,price,pnl);self.data["positions"].remove(p)

    def _target_touched(self, live, direction, spec, observed, new_extreme):
        target=Decimal(str(live["entry_price"]))+direction*live["target_ticks"]*Decimal(str(spec["tick"]))
        extreme=Decimal(str(new_extreme)) if new_extreme is not None and math.isfinite(new_extreme) and 0<new_extreme<10000000 else observed
        if (observed-target)*direction<0 and (extreme-target)*direction<0:return False
        # A limit touch exits at the configured target, not the best point of the wick.
        self._close(live,"target",float(target))
        return True

    def close_manually(self,symbol):
        with self.lock:
            if not isinstance(symbol,str):raise Error("合约无效")
            p=next((x for x in self.data["positions"] if x["symbol"]==symbol and x["manual"]),None)
            if p is None:raise Error("未找到待手动处理的模拟持仓")
            if self.clock()-self.last.get(symbol,0)>=30 or symbol not in self.quotes:raise Error("行情过期，未模拟平仓")
            self._close(p,"manual",self.quotes[symbol]);self.save();return self.state()

    def observe(self,symbol,period,open_time,confirmed_time,price,volume,signal,*,new_low=None,new_high=None,bar_price_range=None):
        with self.lock:
            spec=self.specs.get(symbol); now=self.clock()
            if not spec or period not in PERIODS or not 0<=now-open_time<period+90 or not 0<price<10000000 or not math.isfinite(price):return
            live=next((p for p in self.data["positions"] if p["symbol"]==symbol),None)
            plan=next((p for p in self.data["plans"] if p["symbol"]==symbol and p["period"]==period and p["enabled"]),None) if symbol in self.data["started_contracts"] else None
            if (live and live["period"]!=period) or (not plan and not live):return
            token=(open_time,price,volume,bar_price_range)
            old=self.seen.get(symbol)
            if old and (token==old[0] or open_time<old[0][0] or confirmed_time<old[1]):return
            was_fresh=now-self.last.get(symbol,0)<45
            self.last[symbol]=now;self.quotes[symbol]=price
            self.seen[symbol]=(token,confirmed_time)
            paused=self.data["status"]=="paused" or symbol in self.data["paused_contracts"]
            new_signal=(old is not None and was_fresh and confirmed_time>old[1] and signal in (1,-1))
            signal_side="long" if signal==1 else "short"
            if live and not live["manual"]:
                direction=1 if live["side"]=="long" else -1
                stop=Decimal(str(live["entry_price"]))-direction*live["stop_ticks"]*Decimal(str(spec["tick"]))
                observed=Decimal(str(price))
                extreme=new_low if direction==1 else new_high
                extreme=Decimal(str(extreme)) if extreme is not None and math.isfinite(extreme) and 0<extreme<10000000 else observed
                if (observed-stop)*direction<=0 or (extreme-stop)*direction<=0:
                    # Never let a rebound erase a newly observed wick touch.
                    # A currently observed gap beyond the stop gets a worse fill.
                    stop_fill=observed if (observed-stop)*direction<=0 else stop
                    self._close(live,"stop",float(stop_fill));self.save()
                elif self._target_touched(live,direction,spec,observed,new_high if direction==1 else new_low):
                    self.save()
                elif new_signal and signal==-direction and live.get("exit_mode","reverse")!="fixed":
                    self._close(live,"反向出字",price)
                    if live.get("exit_mode","reverse")=="reverse" and not paused and self.data["status"]=="running" and plan and permits_opening(plan,signal_side):
                        self.data["pending"][symbol]=dict(plan,side=signal_side,pending_at=now)
                    self.save()
                return
            if live:return
            pending=self.data["pending"].get(symbol)
            if pending and paused:
                if now-pending["pending_at"]>30:
                    self.data["pending"].pop(symbol,None);self.save()
                return
            if pending and self.data["status"]=="running" and not paused:
                self.data["pending"].pop(symbol,None)
                if was_fresh and now-pending["pending_at"]<=30 and plan and permits_opening(plan,pending.get("side")) and permits_opening(pending,pending.get("side")):
                    position=dict(pending,entry_price=price,manual=False);position.pop("pending_at")
                    self.data["positions"].append(position);self._fill(position,"open",price)
                self.save();return
            if self.data["status"]=="running" and not paused and plan and new_signal and permits_opening(plan,signal_side):
                self.data["pending"][symbol]=dict(plan,side=signal_side,pending_at=now);self.save()

    def invalidate_market(self,symbol):
        with self.lock:
            self.last.pop(symbol,None);self.quotes.pop(symbol,None);self.seen.pop(symbol,None)
            if self.data["pending"].pop(symbol,None) is not None:self.save()
