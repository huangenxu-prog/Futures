"""Bounded authenticated HTTP adapter; CPU work runs in a separate process."""
import asyncio
import json
import os
import sys
from pathlib import Path
from fastapi import Depends, HTTPException, Request

MAX_BODY=32*1024*1024  # transport protection, not a strategy/data quota

async def bounded_exchange(proc, body, limit):
    """Drain stdout concurrently with input; stop retaining bytes at the limit."""
    async def write():
        try:
            for offset in range(0,len(body),65536):
                proc.stdin.write(body[offset:offset+65536])
                await proc.stdin.drain()
        except (BrokenPipeError,ConnectionResetError):
            pass
        finally:
            proc.stdin.close()
    async def read():
        out=bytearray()
        while True:
            chunk=await proc.stdout.read(65536)
            if not chunk:
                return out
            if len(out)+len(chunk)>limit:
                raise HTTPException(422,"backtest_output_too_large")
            out.extend(chunk)
    writer=asyncio.create_task(write())
    reader=asyncio.create_task(read())
    try:
        _,out=await asyncio.gather(writer,reader)
        await proc.wait()
        return out
    finally:
        for task in (writer,reader):
            if not task.done():
                task.cancel()
        await asyncio.gather(writer,reader,return_exceptions=True)

async def reap_worker(proc,operation):
    """Kill before draining, including a paused stdout pipe, then reap."""
    if proc.returncode is None:
        try: proc.kill()
        except ProcessLookupError: pass
    if not operation.done():
        operation.cancel()
    await asyncio.gather(operation,return_exceptions=True)
    proc.stdin.close()
    while await proc.stdout.read(65536):
        pass
    await proc.wait()

def register_backtest(app,authorize):
    worker=Path(__file__).resolve().with_name("backtest_worker.py")

    @app.post("/v1/backtest/run",dependencies=[Depends(authorize)])
    async def run_backtest(request:Request):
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
        env={"PATH":os.defpath,"LANG":"C.UTF-8","PYTHONUTF8":"1"}
        deps=worker.parent/"backtest_deps"
        if deps.is_dir(): env["PYTHONPATH"]=str(deps)
        proc=await asyncio.create_subprocess_exec(sys.executable,str(worker),
            stdin=asyncio.subprocess.PIPE,stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,env=env)
        operation=asyncio.create_task(bounded_exchange(proc,chunks,MAX_BODY))
        async def wait_disconnect():
            while True:
                message=await request.receive()
                if message["type"]=="http.disconnect":
                    return
        disconnect=asyncio.create_task(wait_disconnect())
        try:
            finished,_=await asyncio.wait({operation,disconnect},return_when=asyncio.FIRST_COMPLETED)
            if operation not in finished:
                raise HTTPException(499,"backtest_cancelled")
            out=operation.result()
            if proc.returncode!=0:
                raise HTTPException(422,"backtest_invalid_or_failed")
            try:
                result=json.loads(out)
            except (ValueError,UnicodeError):
                raise HTTPException(502,"backtest_invalid_result")
            if not isinstance(result,dict) or result.get("engine")!="Backtrader":
                raise HTTPException(502,"backtest_invalid_result")
            return result
        finally:
            disconnect.cancel()
            try:
                await reap_worker(proc,operation)
            finally:
                await asyncio.gather(disconnect,return_exceptions=True)
