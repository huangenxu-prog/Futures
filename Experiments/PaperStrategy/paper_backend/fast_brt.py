"""BRT turn signals only, using the fixed source and default inputs.
Source: Uptrick BRT (CC BY-SA 4.0), pinned brt.pine.
"""
from collections import deque
import math

def turns(rows):
    previous=None
    variance=None
    seed=[]
    window=deque(maxlen=8)
    prices=deque(maxlen=9)
    posterior=.5
    trend=0
    out=[]
    alpha=2.0/17.0
    for i,(_,_,_,_,close,_) in enumerate(rows):
        price=math.log(close)
        prices.append(price)
        signal=0
        if previous is not None:
            ret=price-previous
            squared=ret*ret
            prev_variance=variance
            if variance is None:
                seed.append(squared)
                if len(seed)==16:variance=sum(seed)/16
            else:
                variance=alpha*squared+(1-alpha)*variance
            window.append(squared)
            if variance is not None:
                sigma=math.sqrt(max(variance if prev_variance is None else prev_variance,1e-12))
                z=max(-3.,min(3.,ret/sigma))
                prior=.035+(1.0-2.0*.035)*posterior
                n=prior*math.exp(.8*z)
                posterior=max(.000001,min(.999999,n/(n+1.-prior)))
                if i>=16 and len(window)==8:
                    structure=(price-prices[0])/max(math.sqrt(sum(window)),1e-10)
                    target=1 if posterior>=.75 and structure>=.4 else (-1 if (1.-posterior)>=.75 and structure<=-.4 else 0)
                    if target and target!=trend:
                        trend=signal=target
        previous=price
        out.append(signal)
    return out
