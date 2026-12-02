#!/usr/bin/env python3
"""Create a local personal-use copy of an unsigned Futures IPA; never upload it."""
import argparse
import pathlib
import plistlib
import zipfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("ipa", type=pathlib.Path)
parser.add_argument("output", type=pathlib.Path, nargs="?")
args=parser.parse_args()
source=args.ipa
output=args.output or source.with_name(source.stem+"-personal.ipa")
if source.resolve()==output.resolve() or output.exists():
    parser.error("output must be a new file")
with zipfile.ZipFile(source) as src:
    infos=src.infolist()
    names=[item.filename for item in infos]
    plist="Payload/Futures.app/Info.plist"
    required=["Payload/Futures.app/ChartAssets/Vela/licenses/Vela.txt",
              "Payload/Futures.app/ChartAssets/Vela/licenses/Vela-NOTICE.txt"]
    if names.count(plist)!=1 or any(names.count(p)!=1 for p in required):
        parser.error("expected a Futures IPA with intact Vela notices")
    if any("/_CodeSignature/" in p for p in names):
        parser.error("use unsigned IPA before signing")
    data=plistlib.loads(src.read(plist))
    data["QIHUI_PRIVATE_CHART_DISPLAY"]=True
    with zipfile.ZipFile(output,"x") as dst:
        for item in infos:
            payload=plistlib.dumps(data,fmt=plistlib.FMT_BINARY) if item.filename==plist else src.read(item)
            dst.writestr(item,payload)
    with zipfile.ZipFile(output) as dst:
        assert plistlib.loads(dst.read(plist))["QIHUI_PRIVATE_CHART_DISPLAY"] is True
        assert all(src.read(p)==dst.read(p) for p in required)
        assert dst.testzip() is None
print(output)
