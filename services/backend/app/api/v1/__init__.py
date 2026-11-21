"""Version 1 of the public API."""

from fastapi import APIRouter

from app.api.v1 import info

API_V1_PREFIX = "/api/v1"

router = APIRouter(prefix=API_V1_PREFIX)
router.include_router(info.router)
