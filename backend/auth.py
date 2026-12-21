"""Who calls the API: the Supabase session token of the app, checked with the project's public keys.

Supabase signs access tokens with ES256 and publishes its public keys at <SUPABASE_URL>/auth/v1/.well-known/jwks.json,
so the API needs no secret to check them. The SmartPlant role is app_metadata.role, which only an administrator can
set: operator, technician or safety_manager. A user without a role is an operator, the least privileged one.
"""

from dataclasses import dataclass
from functools import lru_cache

import jwt
from fastapi import Header, HTTPException

import config

ROLES = ("operator", "technician", "safety_manager")


@dataclass(frozen=True)
class User:
    id: str
    email: str
    role: str


@lru_cache
def public_keys() -> jwt.PyJWKClient:
    return jwt.PyJWKClient(f"{config.SUPABASE_URL}/auth/v1/.well-known/jwks.json", lifespan=3600)


def verify(token: str) -> User:
    """The user behind a valid Supabase access token. Raises jwt.PyJWTError otherwise."""
    key = public_keys().get_signing_key_from_jwt(token)
    claims = jwt.decode(token, key.key, algorithms=["ES256", "RS256"], audience="authenticated",
                        issuer=f"{config.SUPABASE_URL}/auth/v1", leeway=30, options={"require": ["exp", "sub"]})
    role = (claims.get("app_metadata") or {}).get("role")
    return User(id=claims["sub"], email=claims.get("email", ""), role=role if role in ROLES else "operator")


def current_user(authorization: str | None = Header(default=None)) -> User:
    """FastAPI dependency: the signed-in user, or 401. AUTH_DISABLED, for local development only, skips the check."""
    if config.AUTH_DISABLED:
        return User(id="local", email="local@smartplant", role=config.LOCAL_ROLE)
    if not config.SUPABASE_URL:
        raise HTTPException(status_code=503, detail="Authentification non configurée : SUPABASE_URL manque.")
    scheme, _, token = (authorization or "").partition(" ")
    if scheme.lower() != "bearer" or not token:
        raise HTTPException(status_code=401, detail="Connexion requise.", headers={"WWW-Authenticate": "Bearer"})
    try:
        return verify(token)
    except jwt.PyJWKClientConnectionError:
        raise HTTPException(status_code=503, detail="Service d'authentification injoignable.") from None
    except jwt.PyJWTError:
        raise HTTPException(status_code=401, detail="Session invalide ou expirée : reconnectez-vous.",
                            headers={"WWW-Authenticate": "Bearer"}) from None
