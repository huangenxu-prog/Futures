"""Assemble test-only, self-contained resources from the verified upstream bytes."""
import hashlib
import json
import pathlib
import re
import shutil
import sys

root = pathlib.Path(__file__).resolve().parent
native = len(sys.argv) == 2
dest = pathlib.Path(sys.argv[1]).resolve() if native else root / "iOSProbe" / "ChartProbe"
dest.mkdir(parents=True, exist_ok=True)
scripts = ["lightweight-charts.js", "projection.js", "visual-primitive.js",
           "vela-interaction.js", "vela-drawing-adapter.js", "vela-input-adapter.js", "model-delta.js", "host.js"]
scripts.append("native-bridge.js" if native else "ios-fixture.js")
for filename in scripts + ["Vela-interaction-LICENSE.txt", "Vela-interaction-NOTICE.txt"]:
    shutil.copyfile(root / filename, dest / filename)
shutil.copyfile(root / "PineRuntime" / "LICENSE", dest / "PineTS-LICENSE.txt")
for filename in ["LightweightCharts-LICENSE.txt", "LightweightCharts-NOTICE.txt"]:
    if (root / filename).is_file():
        shutil.copyfile(root / filename, dest / filename)
parts = ["PineRuntime/offline-runtime.js", "PineRuntime/pinets.js",
         "PineRuntime/lightweight-session-runtime.js", "vela-objects.js", "projection.js", "model-delta.js"]
source = (root / "worker.js").read_text()
source, count = re.subn(r"^importScripts\([^\n]*\);\s*$", "", source, count=1, flags=re.M)
assert count == 1, "Unexpected worker import list"
# Each unchanged upstream script is isolated by a statement separator.
bundle = "\n;\n".join((root / p).read_text() for p in parts) + "\n;\n" + source
(dest / "bundled-worker-source.js").write_text("globalThis.QihuiBundledWorkerSource=" + json.dumps(bundle) + ";\n")
if not native:
    (dest / "brt-fixture-source.js").write_text("globalThis.QihuiBRTFixtureSource=" + json.dumps((root / "uptrick-brt.pine").read_text()) + ";\n")
html = (root / "index.html").read_text()
assert "worker-src 'self'" in html
html = html.replace("worker-src 'self'", "worker-src blob:")
if native:
    html = html.replace('<script src="host.js"></script>', '<script src="bundled-worker-source.js"></script><script src="host.js"></script><script src="native-bridge.js"></script>')
    # Actual page activates the verified Vela controller without URL flags.
    host = (dest / "host.js").read_text()
    host = host.replace("new URLSearchParams(location.search).get('interaction')==='vela'?", "true?")
    (dest / "host.js").write_text(host)
else:
    html = html.replace('<script src="host.js"></script>', '<script src="bundled-worker-source.js"></script><script src="brt-fixture-source.js"></script><script src="host.js"></script><script src="ios-fixture.js"></script>')
(dest / "index.html").write_text(html)
manifest = {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in [root / s for s in parts + ["worker.js", "uptrick-brt.pine", "lightweight-charts.js", "vela-interaction.js"]]}
(dest / "manifest.json").write_text(json.dumps(manifest, indent=2))
print("LW_IOS_OFFLINE_BUNDLE", json.dumps(manifest))
