"""ParrotFlow on Modal: billed by the second, off when nobody talks.

    modal deploy server/modal_app.py

Settings come from the shell: see README.md.
"""
import os
from pathlib import Path

import modal

ROOT = Path(__file__).resolve().parents[1]
NAME = os.environ.get("PARROTFLOW_NAME", "parrotflow")
# Kept, and most. A dictation is short and wide: 16 threads read a 17 s one in 3 s, 4 threads in 10 s.
CPU, THREADS = (2.0, 16.0), 16
app = modal.App(NAME)
if modal.is_local():
    image = modal.Image.from_dockerfile(
        ROOT / "server/Dockerfile", context_dir=ROOT, build_args={"PARAKEET": os.environ.get("PARROTFLOW_PARAKEET", "app")},
        ignore=["**", "!server/**", "!windows-core/**"])
    for given, at in ((os.environ.get("PARROTFLOW_SETTINGS"), "/config"), (os.environ.get("PARROTFLOW_PAGE"), "/page")):
        if given:
            image = image.add_local_dir(Path(given).expanduser(), at)
    passed = {k: v for k, v in os.environ.items() if k in (
        "PARROTFLOW_KEYS", "PARROTFLOW_OPEN", "PARROTFLOW_ORIGINS", "PARROTFLOW_PER_MINUTE", "PARROTFLOW_PER_HOUR",
        "PARROTFLOW_PER_DAY", "PARROTFLOW_LONGEST", "PARROTFLOW_LOG")}
    if "PARROTFLOW_KEYS" not in passed and passed.get("PARROTFLOW_OPEN") != "1":
        raise SystemExit("Set PARROTFLOW_KEYS, or PARROTFLOW_OPEN=1 to serve anyone.")
    secret = modal.Secret.from_dict({**passed, "PARROTFLOW_THREADS": str(THREADS)})
else:
    image, secret = None, modal.Secret.from_dict({})
# "us", "eu" or "ap" keeps the work there, for 15 % more. The nearest door goes with it. Modal fixes the door at the first deploy of a name.
REGION = os.environ.get("PARROTFLOW_REGION")
WHERE = {"region": REGION, "routing_region": {"eu": "eu-west", "ap": "ap-south"}.get(REGION, "us-east")} if REGION else {}
counts = modal.Dict.from_name(f"{NAME}-limits", create_if_missing=True)


@app.cls(image=image, cpu=CPU, memory=6144, secrets=[secret], enable_memory_snapshot=True, timeout=180,
         scaledown_window=int(os.environ.get("PARROTFLOW_STAY", 60)), max_containers=int(os.environ.get("PARROTFLOW_MOST", 2)), **WHERE)
@modal.concurrent(max_inputs=20)
class Server:
    @modal.enter(snap=True)
    async def load(self):
        import web

        class Shared(web.Limits):
            """One count for all containers."""

            async def add(self, name):
                try:
                    now = await counts.get.aio(name, 0) + 1
                    await counts.put.aio(name, now)
                    return now
                except Exception:
                    return await super().add(name)

        self.engine = web.Engine()
        await self.engine.start()
        self.web = web.build(self.engine, Shared())

    @modal.asgi_app()
    def serve(self):
        return self.web
