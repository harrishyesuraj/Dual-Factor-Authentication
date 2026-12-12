"""FastAPI application entry point: uvicorn main:app (single worker)."""

import logging

from fastapi import FastAPI

from config import settings
from database.database import init_db
from routes import (
    admin_auth,
    authentication,
    cards,
    device_api,
    devices,
    dev,
    logs,
    users,
)

logger = logging.getLogger(__name__)

logging.basicConfig(level=logging.INFO)

app = FastAPI(title="Dual-Factor Authentication Backend")

init_db()

app.include_router(device_api.router)
app.include_router(authentication.router)
app.include_router(admin_auth.router)
app.include_router(users.router)
app.include_router(cards.router)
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
