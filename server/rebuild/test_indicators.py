"""Independent scalar reference derived from frozen Swift numerical semantics.

These tests are not Swift runtime parity or external terminal certification.
"""
import math
import numpy as np
import pytest
import talib

from indicators import ma,wma,ema,chinese_sma,native_double_line,atr,standard_macd

def same(a,b):
    np.testing.assert_allclose(a,b,rtol=1e-11,atol=1e-9,equal_nan=True)

def swift_exponential(values,alpha):
    prev=None
    out=[]
    for v in values:
        if not math.isfinite(v):
            prev=None
            out.append(np.nan)
        else:
            prev=v if prev is None else prev+alpha*(v-prev)
            out.append(prev)
    return np.array(out)

def swift_window(values,n,weighted=False):
    out=np.full(len(values),np.nan)
    for i in range(n-1,len(values)):
        w=values[i-n+1:i+1]
        if np.isfinite(w).all():
            out[i]=sum((j+1)*v for j,v in enumerate(w))/(n*(n+1)/2) if weighted else sum(w)/n
    return out

def prices():
    rng=np.random.default_rng(1130)
    x=2500+np.cumsum(rng.normal(0,3,1500))
    x[[0,10,11,777]]=np.nan
    return x

@pytest.mark.parametrize("n",[1,2,5,20,50,500])
def test_native_moving_averages(n):
    x=prices()
    same(ma(x,n),swift_window(x,n))
    same(wma(x,n),swift_window(x,n,True))
    same(ema(x,n),swift_exponential(x,2/(n+1)))
    same(chinese_sma(x,n,1),swift_exponential(x,1/n))

def test_double_line_and_forming_candle():
    x=prices()
    y1,y2=native_double_line(x)
    same(y1,swift_exponential(swift_exponential(x,2/21),2/51))
    same(y2,swift_exponential(x,2/51))
    changed=x.copy()
    changed[-1]+=100
    a,b=native_double_line(changed)
    same(a[:-1],y1[:-1])
    same(b[:-1],y2[:-1])
    assert a[-1]!=y1[-1] and b[-1]!=y2[-1]
    # Prefix stability: the forming bar is a replacement, not an extra step.
    a,b=native_double_line(x[:-1])
    same(a,y1[:-1])
    same(b,y2[:-1])

@pytest.mark.parametrize("n",[1,2,14,100])
def test_native_atr(n):
    c=prices()[12:700]
    h=c+2
    l=c-3
    tr=np.r_[h[0]-l[0],np.maximum.reduce([h[1:]-l[1:],abs(h[1:]-c[:-1]),abs(l[1:]-c[:-1])])]
    ref=np.full(len(c),np.nan)
    ref[n-1]=np.mean(tr[:n])
    for i in range(n,len(c)):
        ref[i]=ref[i-1]+(tr[i]-ref[i-1])/n
    same(atr(h,l,c,n),ref)

def test_macd_is_explicitly_standard_only():
    close=prices()[12:700]
    actual=standard_macd(close)
    for a,b in zip(actual,talib.MACD(close,fastperiod=12,slowperiod=26,signalperiod=9)):
        same(a,b)

def test_invalid_inputs():
    with pytest.raises(ValueError): ema([1,2],0)
    with pytest.raises(ValueError): ma([1,float("inf")],2)
    with pytest.raises(ValueError): chinese_sma([1,2],2,3)
    with pytest.raises(ValueError): atr([1],[2],[1],1)


@pytest.mark.parametrize("n",[2,5,20,50,500])
def test_extended_native_averages(n):
    from indicators import hma,dema,tema,wilder
    x=prices()
    a=swift_exponential(x,2/(n+1))
    b=swift_exponential(a,2/(n+1))
    c=swift_exponential(b,2/(n+1))
    same(dema(x,n),2*a-b)
    same(tema(x,n),3*a-3*b+c)
    h=swift_window(x,max(1,n//2),True)
    l=swift_window(x,n,True)
    same(hma(x,n),swift_window(2*h-l,max(1,int(math.sqrt(n))),True))
    out=np.full(len(x),np.nan)
    count=0
    seed=0.
    previous=None
    for i,v in enumerate(x):
        if not math.isfinite(v):
            count,seed,previous=0,0.,None
        elif previous is not None:
            previous+=(v-previous)/n
            out[i]=previous
        else:
            count+=1
            seed+=v
            if count==n:
                previous=seed/n
                out[i]=previous
    same(wilder(x,n),out)

def test_rolling_functions_and_std_semantics():
    from indicators import extrema,rolling_sum,rolling_std
    x=np.array([1.,2.,3.,np.nan,3.,4.,5.])
    same(extrema(x,3),[np.nan,np.nan,3,np.nan,np.nan,np.nan,5])
    same(extrema(x,3,False),[np.nan,np.nan,1,np.nan,np.nan,np.nan,3])
    same(rolling_sum(x,3),[np.nan,np.nan,6,np.nan,np.nan,np.nan,12])
    same(rolling_std(x,3),[np.nan,np.nan,np.sqrt(2/3),np.nan,np.nan,np.nan,np.sqrt(2/3)])
    same(rolling_std(x,3,True),[np.nan,np.nan,1,np.nan,np.nan,np.nan,1])
