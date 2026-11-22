"""Version 1 of the public API."""

from fastapi import APIRouter

from app.api.v1 import info
from app.modules.identity.router import auth_router, users_router
from app.modules.intelligence.router import router as ai_router
from app.modules.sync.router import router as sync_router

API_V1_PREFIX = "/api/v1"

router = APIRouter(prefix=API_V1_PREFIX)
router.include_router(info.router)
router.include_router(auth_router)
router.include_router(users_router)
router.include_router(sync_router)
router.include_router(ai_router)
