"""The HTTP side of the server: a key, limits, and one `ParrotFlow --serve` behind them.

    POST /api/hear   16 kHz mono 16-bit PCM or WAV -> {"heard", "final", "language", "ms"}
    POST /api/text   {"text"}                      -> the same, from text
    GET  /api/wake   {"ready", "waking"}           -> starts the models

It keeps no sound and no text. Settings are environment variables; see README.md.
"""
import asyncio
import collections
import contextlib
import hashlib
import json
import os
import secrets
import shutil
import tempfile
import time
import wave
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

RATE = 32_000  # bytes per second
number = lambda name, default: int(os.environ.get(name, default))  # noqa: E731


def settle():
    """The folder PARROTFLOW_CONFIG_DIR names must be writable: the app fills it."""
    given, used = Path(os.environ.get("PARROTFLOW_SETTINGS", "/config")), Path(os.environ["PARROTFLOW_CONFIG_DIR"])
    used.mkdir(parents=True, exist_ok=True)
    if given.is_dir():
        shutil.copytree(given, used, dirs_exist_ok=True)
    if not (used / "config.yaml").exists():
        shutil.copy(Path(os.environ["PARROTFLOW_BUILT_IN"]) / "config.example.yaml", used / "config.yaml")


class Engine:
    def __init__(self):
        self.process = None
        self.lock = asyncio.Lock()
        self.ready = False

    async def start(self):
        settle()
        # A log line would hold what was said.
        self.process = await asyncio.create_subprocess_exec(
            os.environ.get("PARROTFLOW_BINARY", "ParrotFlow"), "--serve",
            stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL, limit=1 << 22)
        first = await self.line(120)
        if not first.get("ready"):
            raise RuntimeError(first.get("error", "the models did not load"))
        self.ready = True

    async def line(self, seconds):
        while True:
            line = await asyncio.wait_for(self.process.stdout.readline(), seconds)
            if not line:
                raise RuntimeError("the engine stopped")
            if line.startswith(b"{"):
                return json.loads(line)

    async def ask(self, request):
        async with self.lock:
            if self.process is None or self.process.returncode is not None:
                self.ready = False
                await self.start()
            try:
                self.process.stdin.write(json.dumps(request).encode() + b"\n")
                await self.process.stdin.drain()
                return await self.line(60)
            except BaseException:
                # The next answer would belong to this request.
                self.ready = False
                with contextlib.suppress(ProcessLookupError):
                    self.process.kill()
                await self.process.wait()
                raise


class Limits:
    """Per visitor and minute, per visitor and hour, everyone and day. In memory: one count per container."""

    def __init__(self):
        self.minute, self.hour, self.day = number("PARROTFLOW_PER_MINUTE", 0), number("PARROTFLOW_PER_HOUR", 0), number("PARROTFLOW_PER_DAY", 0)
        self.counts = collections.Counter()

    async def add(self, name):
        self.counts[name] += 1
        if len(self.counts) > 20_000:
            self.counts.clear()
        return self.counts[name]

    async def full(self, visitor):
        now = int(time.time())
        rules = ((f"{visitor}:m{now // 60}", self.minute), (f"{visitor}:h{now // 3600}", self.hour), (f"d{now // 86400}", self.day))
        rules = [(name, most) for name, most in rules if most]
        counts = await asyncio.gather(*(self.add(name) for name, _ in rules))
        return any(count > most for count, (_, most) in zip(counts, rules))


def build(engine=None, limits=None):
    engine, limits = engine or Engine(), limits or Limits()
    keys = [k.strip() for k in os.environ.get("PARROTFLOW_KEYS", "").split(",") if k.strip()]
    longest = number("PARROTFLOW_LONGEST", 120)
    if not keys and os.environ.get("PARROTFLOW_OPEN") != "1":
        raise SystemExit("Set PARROTFLOW_KEYS, or PARROTFLOW_OPEN=1 to serve anyone.")

    @contextlib.asynccontextmanager
    async def life(_):
        if engine.process is None:
            await engine.start()
        yield
        if engine.process and engine.process.returncode is None:
            engine.process.kill()

    api = FastAPI(docs_url=None, redoc_url=None, openapi_url=None, lifespan=life)
    if origins := os.environ.get("PARROTFLOW_ORIGINS"):
        api.add_middleware(CORSMiddleware, allow_origins=[o.strip() for o in origins.split(",")],
                           allow_methods=["GET", "POST"], allow_headers=["authorization", "content-type", "x-demo-key"])

    def refuse(code, why):
        return JSONResponse({"error": why}, code)

    def known(request):
        given = request.headers.get("x-demo-key") or request.headers.get("authorization", "").removeprefix("Bearer ")
        return not keys or any([secrets.compare_digest(given.encode(), k.encode()) for k in keys])

    def visitor(request):
        """Never the address itself. It changes each day."""
        host = request.client.host if request.client else "?"
        return hashlib.sha256(f"{host} {keys[:1]} {time.strftime('%F')}".encode()).hexdigest()[:16]

    @api.get("/api/wake")
    async def wake(request: Request):
        return {"ready": engine.ready} if known(request) else refuse(401, "key")

    @api.post("/api/hear")
    async def hear(request: Request):
        if not known(request):
            return refuse(401, "key")
        most = longest * RATE + 4096
        if int(request.headers.get("content-length") or most + 1) > most:
            return refuse(413, "long")
        if await limits.full(visitor(request)):
            return refuse(429, "limit")
        body = await request.body()
        with tempfile.NamedTemporaryFile(suffix=".wav") as file:
            if body[:4] == b"RIFF":
                file.write(body)
                file.flush()
            elif len(body) % 2 or len(body) < RATE // 5:
                return refuse(400, "sound")
            else:
                with wave.open(file, "wb") as out:
                    out.setparams((1, 2, 16_000, 0, "NONE", None))
                    out.writeframes(body)
                file.flush()
            said = await engine.ask({"wav": file.name})
        return refuse(400, "sound") if "error" in said else said

    @api.post("/api/text")
    async def text(request: Request):
        if not known(request):
            return refuse(401, "key")
        if await limits.full(visitor(request)):
            return refuse(429, "limit")
        given = (await request.json()).get("text", "")
        if not isinstance(given, str) or not 0 < len(given) <= 5000:
            return refuse(400, "text")
        return await engine.ask({"text": given})

    if (page := Path(os.environ.get("PARROTFLOW_PAGE", "/page"))).is_dir():
        api.mount("/", StaticFiles(directory=page, html=True))
    return api
