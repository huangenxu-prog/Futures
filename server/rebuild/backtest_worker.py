"""One-shot, offline backtest worker. No account/session access."""
import json
import sys
from ohlc_backtest import Request, run

def main():
    try:
        data=sys.stdin.buffer.read(8*1024*1024+1)
        if len(data)>8*1024*1024:
            raise ValueError("oversize")
        request=Request.model_validate_json(data)
        result=run(request)
        sys.stdout.write(json.dumps(result,ensure_ascii=False,allow_nan=False))
    except Exception as exc:
        sys.stderr.write(type(exc).__name__+"\n")
        raise SystemExit(1) from None

if __name__=="__main__":
    main()
