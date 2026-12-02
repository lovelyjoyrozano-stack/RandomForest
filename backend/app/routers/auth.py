from fastapi import APIRouter, Depends, HTTPException, Request
from datetime import datetime, timedelta, timezone
import hashlib
import hmac
import secrets
import smtplib
from email.message import EmailMessage
from sqlalchemy import func, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from ..database import get_db
from ..models import User, PasswordResetToken
from ..config import get_settings
from ..schemas import (
    LoginIn,
    RegisterIn,
    TokenOut,
    UserOut,
    ForgotPasswordIn,
    ProfileUpdate,
    UserProfileOut,
    VerifyPasswordOTPIn,
    ResetPasswordIn,
)
import logging

log = logging.getLogger(__name__)

from ..security import (
    burn_hash_time, create_access_token, get_current_user, hash_password,
    login_throttle, verify_password,
)

router = APIRouter(tags=["Authentication"])


@router.post("/register", status_code=201)
def register(data: RegisterIn, db: Session = Depends(get_db)):
    taken = db.scalar(select(User.user_id).where(func.lower(User.username) == data.username.lower()))
    if taken:
        raise HTTPException(status_code=409, detail="Username already exists.")
    if db.scalar(select(User.user_id).where(func.lower(User.email) == data.email.lower())):
        raise HTTPException(status_code=409, detail="Email address already exists.")

    user = User(
        full_name=data.full_name,
        username=data.username,
        email=data.email,
        password=hash_password(data.password),
        role="Farmer",
    )
    db.add(user)
    try:
        db.commit()
    except IntegrityError:  # lost a race with another registration
        db.rollback()
        raise HTTPException(status_code=409, detail="Username already exists.")
    db.refresh(user)
    return {"message": "Farmer registered successfully.", "user": UserOut.model_validate(user)}


@router.post("/login", response_model=TokenOut)
def login(data: LoginIn, request: Request, db: Session = Depends(get_db)):
    username = data.username.strip()
    key = f"{request.client.host if request.client else '?'}:{username.lower()}"
    login_throttle.check(key)

    user = db.scalar(select(User).where(User.username == username))
    if user is None:
        burn_hash_time(data.password)
        ok = False
    else:
        ok = verify_password(data.password, user.password)

    # One message for unknown user / wrong password / wrong role: no account probing.
    if not ok or (data.role and data.role.strip().lower() != (user.role or "").lower()):
        login_throttle.fail(key)
        raise HTTPException(status_code=401, detail="Invalid username or password.")

    login_throttle.reset(key)
    token, expires_in = create_access_token(user)
    return TokenOut(
        message="Login successful.",
        access_token=token,
        expires_in=expires_in,
        user=UserOut.model_validate(user),
    )


@router.get("/me", response_model=UserOut)
def me(user: User = Depends(get_current_user)):
    return user


@router.get("/me/profile", response_model=UserProfileOut)
def get_profile(user: User = Depends(get_current_user)):
    return user


@router.patch("/me/profile", response_model=UserProfileOut)
def update_profile(
    data: ProfileUpdate,
    db: Session = Depends(get_db),
    user: User = Depends(get_current_user),
):
    user.full_name = data.full_name
    db.commit()
    db.refresh(user)
    return user



GENERIC_RESET_MESSAGE = (
    "If an account with that email exists, a verification code will be sent."
)


def _send_reset_otp_email(email: str, otp: str) -> None:
    settings = get_settings()

    if not all([
        settings.email_host,
        settings.email_username,
        settings.email_password,
        settings.email_from,
    ]):
        raise RuntimeError("Email service is not configured")

    msg = EmailMessage()
    msg["Subject"] = "CropWise Password Reset Verification Code"
    msg["From"] = settings.email_from
    msg["To"] = email
    msg.set_content(
        "You requested to reset your CropWise password.\n\n"
        f"Your verification code is: {otp}\n\n"
        "This code expires in 5 minutes.\n"
        "You have a maximum of 5 attempts to enter the correct code.\n\n"
        "If you did not request this, please ignore this email."
    )

    smtp_password = settings.email_password
    if settings.email_host.strip().lower() in {
        "smtp.gmail.com",
        "smtp.googlemail.com",
    }:
        # Gmail displays App Passwords in groups separated by spaces. Those
        # separators are visual formatting, not part of the SMTP credential.
        smtp_password = "".join(smtp_password.split())

    with smtplib.SMTP(
        settings.email_host,
        settings.email_port,
        timeout=15,
    ) as server:
        if settings.email_use_tls:
            server.starttls()

        server.login(
            settings.email_username,
            smtp_password,
        )
        server.send_message(msg)


@router.post("/password/forgot")
def forgot_password(data: ForgotPasswordIn, db: Session = Depends(get_db)):
    user = db.scalar(
        select(User).where(func.lower(User.email) == data.email.lower())
    )

    if user is not None:
        otp = f"{secrets.randbelow(1_000_000):06d}"
        otp_hash = hashlib.sha256(otp.encode("utf-8")).hexdigest()

        now = datetime.now(timezone.utc).replace(tzinfo=None)

        # Invalidate previous reset requests for this account.
        db.query(PasswordResetToken).filter(
            PasswordResetToken.user_id == user.user_id,
            PasswordResetToken.used.is_(False),
        ).update(
            {PasswordResetToken.used: True},
            synchronize_session=False,
        )

        row = PasswordResetToken(
            user_id=user.user_id,
            token_hash=otp_hash,
            expires_at=now + timedelta(minutes=5),
            used=False,
            attempts=0,
        )

        db.add(row)
        db.commit()

        try:
            _send_reset_otp_email(user.email, otp)
        except Exception:
            log.exception(
                "Password reset OTP email delivery failed for user_id=%s",
                user.user_id,
            )
            row.used = True
            db.commit()

            raise HTTPException(
                status_code=503,
                detail="Unable to send verification code. Please try again later.",
            )

    return {"message": GENERIC_RESET_MESSAGE}


@router.post("/password/verify-otp")
def verify_password_otp(
    data: VerifyPasswordOTPIn,
    db: Session = Depends(get_db),
):
    now = datetime.now(timezone.utc).replace(tzinfo=None)

    user = db.scalar(
        select(User).where(func.lower(User.email) == data.email.lower())
    )

    if user is None:
        raise HTTPException(
            status_code=400,
            detail="Invalid or expired verification code.",
        )

    row = db.scalar(
        select(PasswordResetToken)
        .where(
            PasswordResetToken.user_id == user.user_id,
            PasswordResetToken.used.is_(False),
            PasswordResetToken.expires_at > now,
        )
        .order_by(PasswordResetToken.created_at.desc())
    )

    if row is None:
        raise HTTPException(
            status_code=400,
            detail="Invalid or expired verification code.",
        )

    # Lock the OTP after 5 incorrect attempts.
    if row.attempts >= 5:
        row.used = True
        db.commit()

        raise HTTPException(
            status_code=400,
            detail="Invalid or expired verification code.",
        )

    submitted_hash = hashlib.sha256(
        data.otp.encode("utf-8")
    ).hexdigest()

    if not hmac.compare_digest(row.token_hash, submitted_hash):
        row.attempts += 1

        if row.attempts >= 5:
            row.used = True

        db.commit()

        raise HTTPException(
            status_code=400,
            detail="Invalid or expired verification code.",
        )

    # OTP is correct. Replace its hash with a new random reset token.
    reset_token = secrets.token_urlsafe(32)

    row.token_hash = hashlib.sha256(
        reset_token.encode("utf-8")
    ).hexdigest()

    # The reset token is valid for 10 minutes after OTP verification.
    row.expires_at = now + timedelta(minutes=10)
    row.attempts = 0

    db.commit()

    return {
        "message": "Email verified successfully.",
        "reset_token": reset_token,
    }


@router.post("/password/reset")
def reset_password(data: ResetPasswordIn, db: Session = Depends(get_db)):
    token_hash = hashlib.sha256(
        data.token.encode("utf-8")
    ).hexdigest()

    now = datetime.now(timezone.utc).replace(tzinfo=None)

    # Mark expired reset rows as used.
    db.query(PasswordResetToken).filter(
        PasswordResetToken.expires_at <= now,
        PasswordResetToken.used.is_(False),
    ).update(
        {PasswordResetToken.used: True},
        synchronize_session=False,
    )

    db.flush()

    row = db.scalar(
        select(PasswordResetToken).where(
            PasswordResetToken.token_hash == token_hash,
            PasswordResetToken.used.is_(False),
            PasswordResetToken.expires_at > now,
        )
    )

    if row is None:
        raise HTTPException(
            status_code=400,
            detail="This password-reset request is invalid or expired. Request a new code.",
        )

    user = db.get(User, row.user_id)

    if user is None:
        row.used = True
        db.commit()

        raise HTTPException(
            status_code=400,
            detail="This password-reset request is invalid or expired. Request a new code.",
        )

    user.password = hash_password(data.password)
    row.used = True

    # Invalidate any other active reset requests for this account.
    db.query(PasswordResetToken).filter(
        PasswordResetToken.user_id == user.user_id,
        PasswordResetToken.reset_id != row.reset_id,
        PasswordResetToken.used.is_(False),
    ).update(
        {PasswordResetToken.used: True},
        synchronize_session=False,
    )

    db.commit()

    return {
        "message": "Password updated successfully. You can now log in."
    }
