#!/usr/bin/env python3
"""Build a disposable BRT-only Worker candidate. Never run on App resources."""
import hashlib
import json
import pathlib
import sys

repo=pathlib.Path(__file__).resolve().parents[4]
root=pathlib.Path(sys.argv[1]).resolve()
if root == repo or repo in root.parents:
    raise SystemExit("Scratch directory outside repository required")
lab=repo/"Experiments/PineTS/isolation"
runtime=root/"PineRuntime/lightweight-session-runtime.js"
stock=root/"PineRuntime/pinets.js"
assert hashlib.sha256(stock.read_bytes()).hexdigest()=="0566f4af419ec9cbed3f7dbcd8957d051c85948ea388cd6c528fa9af6e517259"
source=(repo/"Experiments/PineTS/fixtures/uptrick-brt.pine").read_text()
original=runtime.read_text()
patch=(lab/"isolation.js").read_text()

# Only exact fixture source + default inputs. Do not authorize by title,
# ID, substring match, or any externally supplied cacheable flag.
gate="\n  const verifiedBRT = study => study.source === "+json.dumps(source,ensure_ascii=True)+" && Object.keys(study.inputs||{}).length===0;\n"
anchor="  function compiled(study) {"
assert original.count(anchor)==1
candidate=original.replace(anchor,gate+anchor)
anchor="    s.engine=new PineTSLib.PineTS(provider,symbol,timeframe,s.bars.length);"
assert candidate.count(anchor)==1
candidate=candidate.replace(anchor,anchor+"\n    if(verifiedBRT(study)) {\n      // Apply only to this engine instance, not PineTS.prototype.\n      installIsolationExperiment({prototype:s.engine});\n      s.verifiedBRT=true;\n    }")
anchor="const tailAllowed=study.cacheable===true || diagnosticTail===true || (s?.scalar??scalarPlots(study));"
assert candidate.count(anchor)==1
candidate=candidate.replace(anchor,"const tailAllowed=study.cacheable===true || diagnosticTail===true || (s?.scalar??scalarPlots(study)) || (s?.verifiedBRT===true && verifiedBRT(study));")
# Keep production cap 32 and normal 5s execution budget. Replays at cap
# must be checked, not silently suppressed for performance.
runtime.write_text(patch+"\n;\n"+candidate)
print("BRT_CANDIDATE_FIXTURE_SHA256",hashlib.sha256(source.encode()).hexdigest())
print("BRT_CANDIDATE_ADAPTER_SHA256",hashlib.sha256(runtime.read_bytes()).hexdigest())
