"""One-shot, offline backtest worker. No account/session access."""
import json
import sys
from ohlc_backtest import Request, run

MAX_BODY=32*1024*1024  # keep aligned with authenticated HTTP transport

def main():
    try:
        data=sys.stdin.buffer.read(MAX_BODY+1)
        if len(data)>MAX_BODY:
            raise ValueError("oversize")
        request=Request.model_validate_json(data)
        result=run(request)
        for chunk in json.JSONEncoder(ensure_ascii=False,allow_nan=False,separators=(",",":")).iterencode(result):
            sys.stdout.write(chunk)
    except Exception as exc:
        sys.stderr.write(type(exc).__name__+"\n")
        raise SystemExit(1) from None

if __name__=="__main__":
    main()
