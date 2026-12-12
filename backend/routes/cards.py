"""Admin card management. card_uid is unique globally."""

import secrets as secrets_module

from fastapi import APIRouter, Depends, HTTPException, status
from sqlalchemy.orm import Session

from database.database import get_db
from database.models import Card, User
from schemas import CardCreateRequest, CardPatchRequest
from security.authorization import require_admin
from services import clock

router = APIRouter(
    prefix="/api/admin", tags=["admin-cards"], dependencies=[Depends(require_admin)]
)


def _card_dict(card: Card) -> dict:
    created = clock.normalize(card.created_at)
    return {
        "card_id": card.card_id,
        "user_id": card.user_id,
        "card_uid": card.card_uid,
        "status": card.status,
        "created_at": created.isoformat() if created else None,
    }


@router.post("/users/{user_id}/cards", status_code=status.HTTP_201_CREATED)
def create_card(
    user_id: str, payload: CardCreateRequest, db: Session = Depends(get_db)
) -> dict:
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="User not found"
        )
    existing = db.query(Card).filter(Card.card_uid == payload.card_uid).first()
    if existing is not None:
        raise HTTPException(
            status_code=status.HTTP_409_CONFLICT, detail="Card already exists"
        )
    card = Card(
        card_id="CARD_" + secrets_module.token_hex(4).upper(),
        user_id=user.user_id,
        card_uid=payload.card_uid,
        status="active",
        created_at=clock.now(),
    )
    db.add(card)
    db.commit()
    return _card_dict(card)


@router.get("/users/{user_id}/cards")
def list_user_cards(user_id: str, db: Session = Depends(get_db)) -> dict:
    user = db.get(User, user_id)
    if user is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="User not found"
        )
    cards = (
        db.query(Card)
        .filter(Card.user_id == user.user_id)
        .order_by(Card.created_at.asc(), Card.card_id.asc())
        .all()
    )
    return {"items": [_card_dict(c) for c in cards], "total": len(cards)}


@router.patch("/cards/{card_uid}")
def patch_card(
    card_uid: str, payload: CardPatchRequest, db: Session = Depends(get_db)
) -> dict:
    card = db.query(Card).filter(Card.card_uid == card_uid).first()
    if card is None:
        raise HTTPException(
            status_code=status.HTTP_404_NOT_FOUND, detail="Card not found"
        )
    card.status = payload.status
    db.commit()
    return _card_dict(card)
