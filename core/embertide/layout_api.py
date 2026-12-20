"""Bed layouts: one person with the whole bed, or a side each (the default).

PUT /api/layout saves how the bed is normally used (owner). POST /api/layout/live switches a whole-bed home between
the whole bed and split for tonight (anyone who can use the bed). Both return the refreshed snapshot, like the guest routes.
"""

from __future__ import annotations

from typing import Literal

from fastapi import APIRouter, HTTPException, Query, Request
from pydantic import BaseModel, Field

from .api import LEAK_HOLD_MSG, for_viewer
from .models import HARD_MAX_C, HARD_MIN_C


class LayoutBody(BaseModel):
    usual: Literal["sides", "whole"] | None = None
    sleeper: str | None = None
    other: Literal["off", "own_temp"] | None = None
    split_temp_c: float | None = Field(None, ge=HARD_MIN_C, le=HARD_MAX_C)
    back_to_whole: bool | None = None
    back_after_min: int | None = Field(None, ge=30, le=90)


class LiveBody(BaseModel):
    live: Literal["whole", "split"]
    source: str = Field("app", max_length=20, pattern=r"^[a-z_]{1,20}$")


def build_layout_router(state) -> APIRouter:
    r = APIRouter(prefix="/api")

    @r.get("/layout")
    async def get_layout():
        return state.controller.household.layout.model_dump()

    @r.put("/layout")
    async def put_layout(b: LayoutBody, request: Request):
        c = state.controller
        fields = b.model_dump(exclude_unset=True, exclude_none=True)
        # a new "whole" with no sleeper named keeps the saved one; layout_set says if there is none
        try:
            c.layout_set("app", **fields)
        except ValueError as ex:
            raise HTTPException(409, str(ex))
        return for_viewer(await c.tick(), request.scope.get("state", {}).get("principal"))

    @r.post("/layout/live")
    async def post_live(b: LiveBody, request: Request):
        c = state.controller
        lay = c.household.layout
        if lay.usual != "whole" or c._layout_people() is None:
            raise HTTPException(409, "this bed is set up with a side each: choose the whole bed in the bed layout first")
        if b.live == "split" and lay.other == "own_temp" and c.leak_hold:
            raise HTTPException(409, LEAK_HOLD_MSG)
        try:
            c.layout_live(b.live, b.source)
        except ValueError as ex:
            raise HTTPException(409, str(ex))
        return for_viewer(await c.tick(), request.scope.get("state", {}).get("principal"))

    @r.post("/layout/side-on")
    async def post_side_on(request: Request, source: str = Query("app", max_length=20, pattern=r"^[a-z_]{1,20}$")):
        """Split with the other side off: turn that side on for tonight, at its own temperature."""
        c = state.controller
        if c.leak_hold:
            raise HTTPException(409, LEAK_HOLD_MSG)
        try:
            c.layout_side_on(source)
        except ValueError as ex:
            raise HTTPException(409, str(ex))
        return for_viewer(await c.tick(), request.scope.get("state", {}).get("principal"))

    return r
