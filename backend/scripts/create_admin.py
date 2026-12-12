"""Interactive first-admin creation.

Run from backend/:  python -m scripts.create_admin
Prompts for employee_id, name and password (getpass, minimum 12 chars).
"""

import getpass
import secrets as secrets_module
import sys

from database.database import SessionLocal, init_db
from database.models import User
from security.passwords import hash_password
from services import clock


def _prompt_new_password() -> str:
    while True:
        password = getpass.getpass("Password (minimum 12 characters): ")
        if len(password) < 12:
            print("Password must be at least 12 characters.")
            continue
        confirmation = getpass.getpass("Confirm password: ")
        if password != confirmation:
            print("Passwords do not match.")
            continue
        return password


def main() -> int:
    init_db()
    employee_id = input("Employee ID: ").strip()
    name = input("Name: ").strip()
    if not employee_id or not name:
        print("Employee ID and name are required.")
        return 1
    password = _prompt_new_password()

    db = SessionLocal()
    try:
        existing = db.query(User).filter(User.employee_id == employee_id).first()
        if existing is not None:
            print(f"Employee '{employee_id}' already exists.")
            return 1
        user = User(
            user_id="USR_" + secrets_module.token_hex(4).upper(),
            employee_id=employee_id,
            name=name,
            role="admin",
            status="active",
            password_hash=hash_password(password),
            created_at=clock.now(),
        )
        db.add(user)
        db.commit()
        print(f"Admin created: employee_id={user.employee_id} user_id={user.user_id}")
        return 0
    finally:
        db.close()


if __name__ == "__main__":
    sys.exit(main())
