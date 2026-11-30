"""Candidate numerical engine using TA-Lib and Pandas, not a formula parser.

Native Qihui MA/WMA require a full valid window; EMA uses first-value
initialization and restarts after a missing value. No process-wide TA-Lib
compatibility setting is modified. No network or rendering dependencies.
"""
import numpy as np
import pandas as pd
import talib

def array(values):
    x=np.asarray(values,dtype=np.float64)
    if x.ndim!=1 or len(x)>100000:
        raise ValueError("one bounded numeric series required")
    if np.isinf(x).any():
        raise ValueError("infinite values")
    return x

def period(n):
    if type(n) is not int or not 1<=n<=500:
        raise ValueError("invalid period")
    return n

def segmented(x,calculate):
    # TA-Lib's missing-value propagation differs from Qihui. Apply the
    # established library independently to each contiguous valid segment.
    y=np.full(len(x),np.nan)
    edges=np.flatnonzero(np.diff(np.r_[False,np.isfinite(x),False]))
    for start,end in edges.reshape(-1,2):
        y[start:end]=calculate(x[start:end])
    return y

def ma(values,n):
    x=array(values)
    n=period(n)
    return x.copy() if n==1 else segmented(x,lambda v:talib.SMA(v,timeperiod=n))

def wma(values,n):
    x=array(values)
    n=period(n)
    return x.copy() if n==1 else segmented(x,lambda v:talib.WMA(v,timeperiod=n))

def smooth(values,alpha):
    x=array(values)
    if not np.isfinite(alpha) or not 0<=alpha<=1:
        raise ValueError("invalid smoothing coefficient")
    if alpha==0:
        return segmented(x,lambda v:np.full(len(v),v[0]))
    return segmented(x,lambda v:pd.Series(v).ewm(alpha=alpha,adjust=False).mean().to_numpy())

def ema(values,n):
    return smooth(values,2/(period(n)+1))

def chinese_sma(values,n,m):
    n=period(n)
    if type(m) is not int or not 1<=m<=n:
        raise ValueError("invalid smoothing weight")
    return smooth(values,m/n)

def native_double_line(close):
    # Existing Qihui formula: LINE1=EMA(EMA(C,20),50); LINE2=EMA(C,50).
    return ema(ema(close,20),50),ema(close,50)

def atr(high,low,close,n):
    """Native Qihui includes first H-L, unlike default TA-Lib ATR warmup."""
    h,l,c=map(array,(high,low,close))
    n=period(n)
    if not (len(h)==len(l)==len(c)) or not all(np.isfinite(v).all() for v in (h,l,c)) or np.any(h<l):
        raise ValueError("aligned complete OHLC required")
    y=np.full(len(c),np.nan)
    if len(c)<n:
        return y
    tr=talib.TRANGE(h,l,c)
    tr[0]=h[0]-l[0]
    seed=float(np.mean(tr[:n]))
    y[n-1:]=pd.Series(np.r_[seed,tr[n:]]).ewm(alpha=1/n,adjust=False).mean().to_numpy()
    return y

def standard_macd(close,fast=12,slow=26,signal=9):
    """TA-Lib standard semantics, NOT a certified domestic/native substitute."""
    x=array(close)
    if not np.isfinite(x).all():
        raise ValueError("complete close series required")
    fast,slow,signal=map(period,(fast,slow,signal))
    if not 2<=fast<slow or signal<2:
        raise ValueError("invalid MACD parameters")
    return talib.MACD(x,fastperiod=fast,slowperiod=slow,signalperiod=signal)


def hma(values,n):
    n=period(n)
    x=array(values)
    return wma(2*wma(x,max(1,n//2))-wma(x,n),max(1,int(np.sqrt(n))))

def dema(values,n):
    first=ema(values,n)
    return 2*first-ema(first,n)

def tema(values,n):
    first=ema(values,n)
    second=ema(first,n)
    return 3*first-3*second+ema(second,n)

def wilder(values,n):
    n=period(n)
    def calculate(v):
        out=np.full(len(v),np.nan)
        if len(v)>=n:
            out[n-1:]=pd.Series(np.r_[np.mean(v[:n]),v[n:]]).ewm(alpha=1/n,adjust=False).mean().to_numpy()
        return out
    return segmented(array(values),calculate)

def extrema(values,n,highest=True):
    n=period(n)
    x=array(values)
    if n==1:
        return x.copy()
    return segmented(x,lambda v:(talib.MAX if highest else talib.MIN)(v,timeperiod=n))

def rolling_sum(values,n):
    n=period(n)
    x=array(values)
    return x.copy() if n==1 else segmented(x,lambda v:talib.SUM(v,timeperiod=n))

def rolling_std(values,n,sample=False):
    # Pandas rolling variance is preferable to E[x*x]-E[x]^2 for
    # high-price nearly-flat instruments. Full valid windows only.
    n=period(n)
    return pd.Series(array(values)).rolling(n,min_periods=n).std(ddof=1 if sample else 0).to_numpy()
