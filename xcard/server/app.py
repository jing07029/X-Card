"""Application factory with JSON errors, CORS, static assets and cleanup."""

import logging
import os
from pathlib import Path

from aiohttp import web
from aiohttp.abc import AbstractAccessLogger
from pydantic import ValidationError

from xcard.config import DB_PATH, PRESETS_DIR, SERVER_HOST, SERVER_PORT, STATIC_DIR, UPLOADS_DIR
from xcard.server import api
from xcard.server.discovery import DISCOVERY_PORT, LanDiscoveryResponder
from xcard.server.network import normalize_public_url, parse_trusted_proxies
from xcard.server.rooms import RoomError, RoomManager
from xcard.server.tunnel import TunnelManager
from xcard.storage.database import Database, NotFoundError

logger = logging.getLogger(__name__)


class SafeAccessLogger(AbstractAccessLogger):
    """Log only the URL path, never credentials or any other query values."""

    def log(self, request, response, time):
        self.logger.info('%s "%s %s HTTP/%s.%s" %s %.6fs',
                         request.remote, request.method, request.path,
                         request.version.major, request.version.minor, response.status, time)


@web.middleware
async def cors_middleware(request: web.Request, handler):
    if request.method == "OPTIONS":
        response = web.Response(status=204)
    else:
        response = await handler(request)
    if not response.prepared:
        response.headers.update({
            "Access-Control-Allow-Origin": "*",
            "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
            "Access-Control-Allow-Headers": "Content-Type, Authorization, X-Profile-Token",
        })
    return response


@web.middleware
async def error_middleware(request: web.Request, handler):
    try:
        return await handler(request)
    except web.HTTPRequestEntityTooLarge:
        return web.json_response({"error": "File exceeds the upload limit", "code": "file_too_large"}, status=413)
    except ValidationError as exc:
        return web.json_response({"error": "Rule validation failed", "code": "validation_error",
                                  "errors": exc.errors(include_context=False, include_input=False)}, status=400)
    except RoomError as exc:
        return web.json_response({"error": str(exc), "code": exc.code}, status=exc.status)
    except NotFoundError:
        return web.json_response({"error": "Requested item not found", "code": "not_found"}, status=404)
    except (ValueError, TypeError) as exc:
        return web.json_response({"error": str(exc), "code": "invalid_request"}, status=400)
    except web.HTTPException as exc:
        return web.json_response({"error": exc.reason, "code": f"http_{exc.status}"},
                                 status=exc.status, headers={k: v for k, v in exc.headers.items()
                                                           if k.lower() in ("allow", "retry-after")})
    except Exception:
        logger.exception("Unhandled request error")
        return web.json_response({"error": "Internal server error", "code": "internal_error"}, status=500)


async def index(request: web.Request) -> web.StreamResponse:
    path = request.app[api.STATIC] / "index.html"
    if path.is_file():
        return web.FileResponse(path)
    return web.Response(text="<!doctype html><html><head><title>X-Card</title></head>"
                             "<body><h1>X-Card Server Running</h1></body></html>", content_type="text/html")


async def manifest(request: web.Request) -> web.FileResponse:
    path = request.app[api.STATIC] / "manifest.json"
    if not path.is_file():
        raise web.HTTPNotFound()
    return web.FileResponse(path)


async def shutdown(app: web.Application) -> None:
    await app[api.ROOMS].close()


async def database_context(app: web.Application):
    db = app[api.DB]
    try:
        db.open()
        db.seed_official_presets(app[PRESETS])
        yield
    finally:
        db.close()


PRESETS = web.AppKey("presets_dir", Path)
DISCOVERY = web.AppKey("lan_discovery", LanDiscoveryResponder | None)


async def tunnel_context(app: web.Application):
    manager = app[api.TUNNEL]
    try:
        await manager.start()
        yield
    finally:
        await manager.stop()


async def discovery_context(app: web.Application):
    responder = app[DISCOVERY]
    try:
        await responder.start()
        yield
    finally:
        await responder.stop()


def create_app(*, db_path=None, uploads_dir=None, presets_dir=None, static_dir=None,
               host=SERVER_HOST, port=SERVER_PORT, public_url=None, tunnel=None,
               trusted_proxies: set[str] | None = None, timer_scale=1.0,
               enable_discovery: bool = False, discovery_port: int = DISCOVERY_PORT) -> web.Application:
    """Build an app whose database connection is owned by cleanup_ctx.

    app[api.DB] exists immediately, but database operations require startup.
    cleanup() before startup is safe: no SQLite connection has been opened.
    on_shutdown closes sockets; cleanup closes SQLite after HTTP handlers drain.
    """
    # The Database object is available immediately; its connection and presets
    # are initialized at startup. A never-started app owns no SQLite connection.
    app = web.Application(client_max_size=6 * 1024 * 1024,
                          middlewares=[cors_middleware, error_middleware])
    db = Database(DB_PATH if db_path is None else db_path, lazy=True)
    app[PRESETS] = Path(PRESETS_DIR if presets_dir is None else presets_dir)
    app[api.DB], app[api.ROOMS] = db, RoomManager(db, timer_scale=timer_scale)
    # uploads_dir is the uploads root, matching config.UPLOADS_DIR.
    app[api.UPLOADS] = Path(UPLOADS_DIR if uploads_dir is None else uploads_dir) / "card_faces"
    app[api.AVATARS] = Path(UPLOADS_DIR if uploads_dir is None else uploads_dir) / "avatars"
    app[api.STATIC] = Path(STATIC_DIR if static_dir is None else static_dir)
    app[api.HOST], app[api.PORT] = host, port
    app[api.PUBLIC_URL] = normalize_public_url(public_url if public_url is not None else os.environ.get("XCARD_PUBLIC_URL"))
    app[api.TRUSTED_PROXIES] = (parse_trusted_proxies(os.environ.get("XCARD_TRUST_PROXY"))
                                if trusted_proxies is None else set(trusted_proxies))
    app[api.TUNNEL] = TunnelManager(port, tunnel if tunnel is not None else os.environ.get("XCARD_TUNNEL", "off"), host=host)
    api.register_routes(app)
    app.router.add_get("/", index)
    app.router.add_get("/manifest.json", manifest)
    app.router.add_get("/static/manifest.json", manifest)
    for directory in ("assets", "css", "js"):
        path = app[api.STATIC] / directory
        if path.is_dir():
            for prefix in (f"/{directory}", f"/static/{directory}"):
                app.router.add_static(prefix, path, follow_symlinks=False)
    app.on_shutdown.append(shutdown)
    app.cleanup_ctx.append(database_context)
    app.cleanup_ctx.append(tunnel_context)
    app[DISCOVERY] = None
    if enable_discovery:
        app[DISCOVERY] = LanDiscoveryResponder(
            http_host=host, http_port=port, rooms_getter=app[api.ROOMS].list_rooms,
            discovery_port=discovery_port,
        )
        app.cleanup_ctx.append(discovery_context)
    return app
