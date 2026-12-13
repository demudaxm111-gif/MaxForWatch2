"""Photo metadata and short-lived watch-sized JPEGs for a single bridge."""
import asyncio
import base64
import binascii
import io
import secrets
import time
from collections import OrderedDict
from urllib.parse import urljoin, urlsplit

import aiohttp
from aiohttp import web
from PIL import Image, ImageOps
from yarl import URL

IMAGE_SUFFIXES = {".jpg", ".jpeg", ".png", ".webp", ".gif", ".heic", ".heif", ".avif", ".bmp", ".tif", ".tiff"}
CDN_DOMAINS = ("oneme.ru", "max.ru", "okcdn.ru", "ok.ru", "mycdn.me", "userapi.com", "vkuserphoto.ru")
MAX_BYTES = 24 * 1024 * 1024


def field(record, *keys):
    for key in keys:
        value = record.get(key) if isinstance(record, dict) else getattr(record, key, None)
        if value is not None and value != "":
            return value
    return None


def kind(item):
    value = field(item, "type", "_type")
    return str(getattr(value, "value", value) or "").upper()


def cdn(url):
    try:
        parts = urlsplit(url)
        host = parts.hostname or ""
        return (parts.scheme == "https" and parts.port in (None, 443) and
                parts.username is None and parts.password is None and
                any(host == d or host.endswith("." + d) for d in CDN_DOMAINS))
    except ValueError:
        return False


def image_url(value):
    if not isinstance(value, str):
        return None
    value = value.strip().replace("&amp;", "&")
    if value.startswith("//"):
        value = "https:" + value
    if value.startswith("http://") and cdn("https:" + value[5:]):
        value = "https:" + value[5:]
    if value.startswith("i.oneme.ru/"):
        value = "https://" + value
    try:
        parts = urlsplit(value)
        if parts.scheme == "https" and parts.hostname and not parts.username and not parts.password:
            return value
    except ValueError:
        pass
    return None


def inline_preview(item):
    data = field(item, "preview_data", "previewData", "preview", "thumbnailData")
    if not isinstance(data, (bytes, str)) or len(data) > 400000:
        return None
    if isinstance(data, bytes) and data.startswith((b"\xff\xd8", b"\x89PNG", b"RIFF", b"GIF8")):
        return data
    try:
        if isinstance(data, str):
            data = data.partition(",")[2] if data.startswith("data:") else data
            data = data.encode("ascii")
        return base64.b64decode(data + b"===", altchars=b"-_") or None
    except (ValueError, binascii.Error):
        return None


def walk_photos(message):
    # A forward may carry its own nested message. Do not copy a quoted
    # photograph onto every reply in the conversation.
    for _ in range(5):
        attachments = field(message, "attaches", "attachments") or []
        for item in attachments:
            tag = kind(item)
            if tag == "FILE":
                name = str(field(item, "name", "fileName") or "").lower()
                mime = str(field(item, "mime_type", "mimeType") or "")
                if not mime.startswith("image/") and not any(name.endswith(ext) for ext in IMAGE_SUFFIXES):
                    continue
            elif tag not in ("PHOTO", "IMAGE", "PICTURE"):
                if not field(item, "photo_id", "photoId", "photo"):
                    continue
            yield message, item
        link = field(message, "link")
        if kind(link) != "FORWARD":
            break
        message = field(link, "message")
        if not message:
            break


async def download(source):
    # Only follow service CDN redirects. The watch cannot supply a URL.
    timeout = aiohttp.ClientTimeout(total=9, connect=4)
    async with aiohttp.ClientSession(timeout=timeout, cookie_jar=aiohttp.DummyCookieJar()) as session:
        for _ in range(4):
            if not cdn(source):
                return None
            async with session.get(URL(source, encoded=True), allow_redirects=False) as response:
                if response.status in (301, 302, 303, 307, 308):
                    source = urljoin(source, response.headers.get("Location", ""))
                    continue
                if response.status != 200 or (response.content_length or 0) > MAX_BYTES:
                    return None
                data = bytearray()
                async for part in response.content.iter_chunked(65536):
                    if len(data) + len(part) > MAX_BYTES:
                        return None
                    data.extend(part)
                return bytes(data)
    return None


def sizes(data):
    with Image.open(io.BytesIO(data)) as original:
        if original.width * original.height > 54000000:
            raise ValueError("Photo too large")
        original.draft("RGB", (880, 880))
        original.thumbnail((880, 880))
        image = ImageOps.exif_transpose(original).convert("RGB")
        versions = {}
        for label, width in (("full", 880), ("thumb", 320)):
            image.thumbnail((width, width))
            dest = io.BytesIO()
            image.save(dest, format="JPEG", quality=83)
            versions[label] = dest.getvalue()
        return versions


class PictureStore:
    def __init__(self):
        self.items = OrderedDict()
        self.slots = asyncio.Semaphore(3)
        self.file_slots = asyncio.Semaphore(3)

    async def resolve(self, client, cid, message, item):
        nested = field(item, "photo", "image")
        url = None
        for record in (item, nested):
            for key in ("base_url", "baseUrl", "url", "originalUrl", "rawUrl", "baseRawUrl", "photoUrl", "src"):
                url = image_url(field(record, key))
                if url:
                    break
            if url:
                break
        if kind(item) == "FILE":
            fid = field(item, "file_id", "fileId")
            if fid is not None:
                async with self.file_slots:
                    try:
                        response = await asyncio.wait_for(client.get_file_by_id(
                            field(message, "chat_id", "chatId") or cid, field(message, "id"), fid), 3)
                        if field(response, "unsafe"):
                            return None
                        url = image_url(field(response, "url")) or url
                    except Exception:
                        pass
        preview = inline_preview(item) or inline_preview(nested)
        if not url:
            url = image_url(field(item, "previewUrl", "preview_url", "thumbnail"))
        if not preview and not url:
            return None
        key = None
        if preview or (url and cdn(url)):
            key = secrets.token_hex(16)
            self.items[key] = {"url": url, "preview": preview, "expires": time.monotonic()+1200,
                               "lock": asyncio.Lock(), "versions": None}
            self.prune()
        return {"source": url, "key": key}

    def prune(self):
        now = time.monotonic()
        while self.items and (len(self.items)>180 or next(iter(self.items.values()))["expires"] < now):
            self.items.popitem(last=False)
        # Keep only recent decoded derivatives in RAM.
        used = 0
        for entry in reversed(self.items.values()):
            if entry["versions"]:
                used += sum(len(v) for v in entry["versions"].values())
                if used > 14 * 1024 * 1024:
                    entry["versions"] = None

    async def serve(self, request):
        self.prune()
        entry = self.items.get(request.match_info["key"])
        if entry is None:
            raise web.HTTPNotFound()
        async with entry["lock"], self.slots:
            if not entry["versions"]:
                data = None
                if entry["url"] and cdn(entry["url"]):
                    try:
                        data = await asyncio.wait_for(download(entry["url"]), 11)
                    except (aiohttp.ClientError, asyncio.TimeoutError, ValueError):
                        pass
                for candidate in (data, entry["preview"]):
                    if not candidate:
                        continue
                    try:
                        entry["versions"] = await asyncio.to_thread(sizes, candidate)
                        break
                    except (OSError, ValueError, Image.DecompressionBombError):
                        continue
            if not entry["versions"]:
                raise web.HTTPBadGateway()
            body = entry["versions"][request.match_info["size"]]
            return web.Response(body=body, content_type="image/jpeg", headers={"Cache-Control": "no-store"})

