"""Offline settlement import. No brokerage login, SDK session or trade command.

Read a previously obtained official settlement statement from stdin.
Use the installed official TqSdk parser; retain only daily net cents.
Run as the trade service's OS user in its private data directory.
"""
import argparse
import getpass
import sys
import time
from pathlib import Path

from .daily_profit import Ledger, galaxy_scope, settlement_record

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--db", required=True, type=Path)
    p.add_argument("--day", required=True)
    args = p.parse_args()
    if sys.stdin.isatty():
        p.error("pipe the official settlement statement on stdin")
    try:
        from tqsdk.lib import parse_settlement_info
    except ImportError:
        print("SETTLEMENT_PARSER_UNAVAILABLE", file=sys.stderr)
        return 2
    try:
        # Do not expose account ID in process arguments or shell history.
        account = getpass.getpass("银河资金账号（不回显）: ")
        raw = sys.stdin.buffer.read(8 * 1024 * 1024 + 1)
        if len(raw) > 8 * 1024 * 1024:
            raise ValueError("statement too large")
        statement = parse_settlement_info(raw.decode("utf-8-sig"))
        day, cents = settlement_record(statement, args.day, account)
        Ledger(args.db).put(galaxy_scope(account), day, cents, int(time.time()), settled=True)
    except Exception as exc:
        # Never print statement, credentials or account ID in logs.
        print("SETTLEMENT_IMPORT_FAILED", type(exc).__name__, file=sys.stderr)
        return 1
    print("SETTLEMENT_IMPORT_OK", day)
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
