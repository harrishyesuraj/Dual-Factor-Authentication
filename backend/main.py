"""FastAPI application entry point: uvicorn main:app (single worker)."""

import logging
from contextlib import asynccontextmanager

from fastapi import FastAPI

from config import settings
from database.database import init_db
from routes import (
    admin_auth,
    admin_reset,
    authentication,
    card_capture,
    cards,
    device_api,
    devices,
    dev,
    face,
    face_admin,
    logs,
    users,
)
from services.face_engine import UnavailableFaceEngine, load_face_engine

logger = logging.getLogger(__name__)

logging.basicConfig(level=logging.INFO)


@asynccontextmanager
async def lifespan(app: FastAPI):
    # Load the face models once at startup. Missing/mismatched models do
    # not stop the backend: face endpoints answer 503 instead.
    app.state.face_engine = load_face_engine(settings.face_detect_score)
    if settings.liveness_mode == "off":
        logger.warning(
            "LIVENESS_MODE=off: face liveness challenges are DISABLED "
            "(dev only, requires ENABLE_DEV_ENDPOINTS=true). "
            "REMOVE OR KEEP DISABLED IN PRODUCTION"
        )
    yield


app = FastAPI(title="Dual-Factor Authentication Backend", lifespan=lifespan)
# Default until lifespan runs (e.g. TestClient without a context manager);
# face endpoints return 503 FACE_ENGINE_UNAVAILABLE with this engine.
app.state.face_engine = UnavailableFaceEngine()

init_db()

app.include_router(device_api.router)
app.include_router(authentication.router)
app.include_router(face.router)
app.include_router(admin_auth.router)
app.include_router(admin_reset.router)
app.include_router(users.router)
app.include_router(face_admin.router)
app.include_router(cards.router)
app.include_router(card_capture.router)
app.include_router(devices.router)
app.include_router(logs.router)

if settings.enable_dev_endpoints:
    # REMOVE OR KEEP DISABLED IN PRODUCTION
    logger.warning(
        "ENABLE_DEV_ENDPOINTS=true: /api/dev/* endpoints are ENABLED. "
        "REMOVE OR KEEP DISABLED IN PRODUCTION"
    )
    app.include_router(dev.router)


@app.get("/health")
def health() -> dict:
    return {"status": "ok"}
