"""Public application metadata."""

from __future__ import annotations

from typing import Annotated

from fastapi import APIRouter, Depends
from pydantic import BaseModel

from app.core.config import Settings, get_app_settings

router = APIRouter(tags=["meta"])


class InfoResponse(BaseModel):
    name: str
    version: str
    api_version: str


@router.get("/info", response_model=InfoResponse, summary="Application information")
async def info(settings: Annotated[Settings, Depends(get_app_settings)]) -> InfoResponse:
    return InfoResponse(name=settings.app_name, version=settings.app_version, api_version="v1")
