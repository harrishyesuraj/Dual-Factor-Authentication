"""Admin device management.

The device secret is returned exactly once (creation/rotation) and is
never included in list/patch responses.
"""

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from database.database import get_db
from database.models import Device
from schemas import DeviceCreateRequest, DevicePatchRequest
from security.authorization import require_admin
from services import clock, device_manager

router = APIRouter(
    prefix="/api/admin", tags=["admin-devices"], dependencies=[Depends(require_admin)]
)


@router.post("/devices", status_code=status.HTTP_201_CREATED)
def create_device(
    payload: DeviceCreateRequest, db: Session = Depends(get_db)
) -> dict:
    if db.get(Device, payload.device_id) is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="Device already exists"
        )
    device, secret = device_manager.create_device(
        db, payload.device_id, payload.name
    )
    db.commit()
    result = device_manager.device_public_dict(device, clock.now())
    result["secret"] = secret  # returned ONCE, here only
    return result


@router.get("/devices")
def list_devices(db: Session = Depends(get_db)) -> dict:
    now_dt = clock.now()
    devices = (
        db.query(Device).order_by(Device.device_id.asc()).all()
    )
    items = [device_manager.device_public_dict(d, now_dt) for d in devices]
    return {"items": items, "total": len(items)}


@router.patch("/devices/{device_id}")
def patch_device(
    device_id: str, payload: DevicePatchRequest, db: Session = Depends(get_db)
) -> dict:
    device = db.get(Device, device_id)
    if device is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Device not found"
        )
    device.status = payload.status
    db.commit()
    return device_manager.device_public_dict(device, clock.now())


@router.post("/devices/{device_id}/rotate-secret")
def rotate_secret(device_id: str, db: Session = Depends(get_db)) -> dict:
    device = db.get(Device, device_id)
    if device is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Device not found"
        )
    secret = device_manager.rotate_device_secret(db, device)
    db.commit()
    return {"device_id": device.device_id, "secret": secret}  # returned ONCE
