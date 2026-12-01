"""Bounded authenticated HTTP adapter; CPU work runs in a separate process."""
import asyncio
import json
import os
import sys
from pathlib import Path
from fastapi import Depends, HTTPException, Request

MAX_BODY=8*1024*1024
TIMEOUT=120

def register_backtest(app,authorize):
    lock=asyncio.Lock()
    worker=Path(__file__).resolve().with_name("backtest_worker.py")

    @app.post("/v1/backtest/run",dependencies=[Depends(authorize)])
    async def run_backtest(request:Request):
        if lock.locked():
            raise HTTPException(429,"backtest_busy")
        size=request.headers.get("content-length")
        transfer=request.headers.get("transfer-encoding","").strip().lower()
        # The ASGI server decodes HTTP/1.1 chunks. HTTP/2 and reverse
        # proxies may also supply a body without Content-Length.
        if transfer and transfer!="chunked":
            raise HTTPException(400,"unsupported_backtest_transfer_encoding")
        if transfer and size is not None:
            raise HTTPException(400,"ambiguous_backtest_framing")
        if size is not None:
            if not size.isascii() or not size.isdecimal() or len(size)>8 or not 0<int(size)<=MAX_BODY:
                raise HTTPException(413,"invalid_backtest_size")
        async with lock:
            chunks=bytearray()
            try:
                async with asyncio.timeout(30):
                    async for chunk in request.stream():
                        if len(chunks)+len(chunk)>MAX_BODY:
                            raise HTTPException(413,"invalid_backtest_size")
                        chunks.extend(chunk)
            except TimeoutError:
                raise HTTPException(408,"backtest_upload_timeout")
            if not chunks or (size is not None and len(chunks)!=int(size)):
                raise HTTPException(400,"invalid_backtest_body")
            # Only the isolated package path is inherited; no SDK credentials.
            env={"PATH":os.defpath,"LANG":"C.UTF-8","PYTHONUTF8":"1",
                 "OPENBLAS_NUM_THREADS":"1","OMP_NUM_THREADS":"1",
                 "MKL_NUM_THREADS":"1"}
            deps=worker.parent/"backtest_deps"
            if deps.is_dir(): env["PYTHONPATH"]=str(deps)
            proc=await asyncio.create_subprocess_exec(sys.executable,str(worker),
                stdin=asyncio.subprocess.PIPE,stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.PIPE,env=env)
            operation=asyncio.create_task(proc.communicate(bytes(chunks)))
            try:
                deadline=asyncio.get_running_loop().time()+TIMEOUT
                while not operation.done():
                    if await request.is_disconnected():
                        raise HTTPException(499,"backtest_cancelled")
                    remaining=deadline-asyncio.get_running_loop().time()
                    if remaining<=0:
                        raise HTTPException(504,"backtest_timeout")
                    await asyncio.wait({operation},timeout=min(.5,remaining))
                out,_=operation.result()
                if proc.returncode!=0 or len(out)>MAX_BODY:
                    raise HTTPException(422,"backtest_invalid_or_failed")
                result=json.loads(out)
                if result.get("engine")!="Backtrader":
                    raise HTTPException(502,"backtest_invalid_result")
                return result
            finally:
                if proc.returncode is None:
                    try: proc.kill()
                    except ProcessLookupError: pass
                await operation
