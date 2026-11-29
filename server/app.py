"""Private HTTP API for the iOS client's read operations."""

import os
from contextlib import asynccontextmanager
from pathlib import Path
from secrets import compare_digest
from typing import Annotated, Literal

from dotenv import load_dotenv
from fastapi import Depends, FastAPI, HTTPException, Path as PathParam, Query, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse, StreamingResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from client import XhsClient
from gateway import XhsGateway
from media import relay


@asynccontextmanager
async def lifespan(app: FastAPI):
    load_dotenv(Path(__file__).with_name(".env"))
    token_file = os.getenv("XHS_PROXY_TOKEN_FILE")
    try:
        token = (
            Path(token_file).read_text(encoding="ascii").strip()
            if token_file
            else os.getenv("XHS_PROXY_TOKEN", "")
        )
    except (OSError, UnicodeError):
        raise RuntimeError("Unable to read XHS_PROXY_TOKEN_FILE") from None
    if len(token) < 32 or not token.isascii() or not token.isprintable() or " " in token:
        raise RuntimeError(
            "Configure XHS_PROXY_TOKEN or XHS_PROXY_TOKEN_FILE with a token of at least 32 characters"
        )

    cookie_file = os.getenv("XHS_COOKIE_FILE")
    app.state.token = token.encode("ascii")
    app.state.gateway = XhsGateway(Path(cookie_file) if cookie_file else None)
    try:
        yield
    finally:
        app.state.gateway.close()


app = FastAPI(
    title="XHS Private Proxy", lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None
)
bearer = HTTPBearer(auto_error=False)


def require_token(
    request: Request,
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)],
) -> XhsGateway:
    if credentials is None or not compare_digest(
        credentials.credentials.encode("utf-8"), request.app.state.token
    ):
        raise HTTPException(401, "unauthorized", headers={"WWW-Authenticate": "Bearer"})
    return request.app.state.gateway


Gateway = Annotated[XhsGateway, Depends(require_token)]


@app.middleware("http")
async def disable_caching(request: Request, call_next):
    response = await call_next(request)
    response.headers["Cache-Control"] = "no-store"
    return response


@app.exception_handler(RequestValidationError)
async def invalid_request(request: Request, error: RequestValidationError) -> JSONResponse:
    return JSONResponse(status_code=422, content={"detail": "invalid_parameters"})


@app.get("/healthz")
def health() -> dict:
    return {"status": "ok"}


@app.get("/v1/me")
def me(gateway: Gateway) -> dict:
    return gateway.call(XhsClient.me)


FeedCategory = Literal[
    "homefeed_recommend",
    "homefeed.fashion_v3",
    "homefeed.food_v3",
    "homefeed.cosmetics_v3",
    "homefeed.movie_and_tv_v3",
    "homefeed.career_v3",
    "homefeed.love_v3",
    "homefeed.household_product_v3",
    "homefeed.gaming_v3",
    "homefeed.travel_v3",
    "homefeed.fitness_v3",
]
SearchSort = Literal["general", "time_descending", "popularity_descending"]


@app.get("/v1/feed")
def feed(
    gateway: Gateway,
    cursor_score: Annotated[str, Query(max_length=512)] = "",
    note_index: Annotated[int, Query(ge=0)] = 0,
    category: FeedCategory = "homefeed_recommend",
) -> dict:
    return gateway.call(lambda client: client.homefeed(cursor_score, note_index, category))


@app.get("/v1/notes/{note_id}")
def note(
    gateway: Gateway,
    note_id: Annotated[str, PathParam(pattern=r"^[A-Za-z0-9_-]{1,64}$")],
    xsec_token: Annotated[str, Query(min_length=1, max_length=2048)],
) -> dict:
    return gateway.call(lambda client: client.note(note_id, xsec_token))


@app.get("/v1/notes/{note_id}/comments")
def note_comments(
    gateway: Gateway,
    note_id: Annotated[str, PathParam(pattern=r"^[A-Za-z0-9_-]{1,64}$")],
    xsec_token: Annotated[str, Query(min_length=1, max_length=2048)],
    cursor: Annotated[str, Query(max_length=512)] = "",
) -> dict:
    return gateway.call(lambda client: client.comments(note_id, xsec_token, cursor))


@app.get("/v1/search")
def search(
    gateway: Gateway,
    q: Annotated[str, Query(pattern=r"\S", max_length=100)],
    page: Annotated[int, Query(ge=1)] = 1,
    sort: SearchSort = "general",
    note_type: Annotated[int, Query(ge=0, le=2)] = 0,
) -> dict:
    return gateway.call(lambda client: client.search(q.strip(), page, sort, note_type))


@app.get("/v1/media", dependencies=[Depends(require_token)])
def media(url: Annotated[str, Query(min_length=1, max_length=8192)]) -> StreamingResponse:
    return relay(url)
