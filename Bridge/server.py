"""Single-owner MAX bridge. Run behind your own HTTPS proxy; no public demo."""
import asyncio
import hmac
import os
import re
import sqlite3
import time
from pathlib import Path
from urllib.parse import urlsplit
from aiohttp import web
from pymax import Client, ConsolePasswordProvider
from pictures import PictureStore, walk_photos, kind, field

def make_app(client, ready, key, db, allow_send=False):
    lock = asyncio.Lock()
    pictures = PictureStore()

    @web.middleware
    async def guard(request, handler):
        if not hmac.compare_digest(request.headers.get("Authorization", "").encode(), ("Bearer " + key).encode()):
            return web.json_response({"error": "Unauthorized"}, status=401)
        if not ready.is_set():
            return web.json_response({"error": "MAX not ready"}, status=503)
        try:
            if request.match_info.route.name == "picture":
                return await asyncio.wait_for(handler(request), timeout=24)
            async with lock:
                return await asyncio.wait_for(handler(request), timeout=25)
        except web.HTTPException:
            raise
        except asyncio.TimeoutError:
            return web.json_response({"error": "Timeout"}, status=504)
        except Exception:
            return web.json_response({"error": "MAX request failed"}, status=502)

    app = web.Application(middlewares=[guard], client_max_size=16*1024)
    db.execute("CREATE TABLE IF NOT EXISTS operations (id TEXT PRIMARY KEY, chat INTEGER, text TEXT, done INTEGER)")
    db.commit()

    def media_url(*values):
        for value in values:
            if not isinstance(value, str) or not value.strip():
                continue
            try:
                url = urlsplit(value.strip())
                if url.scheme == "https" and url.hostname and not url.username and not url.password:
                    return value.strip()
            except ValueError:
                continue
        return None

    def display_name(user):
        for name in getattr(user, "names", []) or []:
            full = (name.name or "").strip()
            parts = " ".join(part.strip() for part in (name.first_name, name.last_name)
                             if part and part.strip())
            if full or parts:
                return full or parts
        return ""

    def avatar(user):
        return media_url(getattr(user, "base_url", None), getattr(user, "base_raw_url", None))

    async def profiles(ids):
        wanted = {uid for uid in ids if uid is not None}
        users = {u.id: u for u in client.contacts or [] if u and u.id in wanted}
        missing = [uid for uid in wanted if not display_name(users.get(uid)) or not avatar(users.get(uid))]
        if missing:
            try:
                async def collect():
                    for start in range(0, len(missing), 50):
                        found = await client.get_users(missing[start:start + 50])
                        for user in found:
                            if user is not None and (display_name(user) or user.id not in users):
                                users[user.id] = user
                await asyncio.wait_for(collect(), timeout=6)
            except Exception:
                # A profile lookup must not hide otherwise readable messages.
                pass
        return users

    def peer(chat, me):
        if chat.type != "DIALOG":
            return None
        for uid in chat.participants:
            if uid != me:
                return uid
        sender = getattr(chat.last_message, "sender", None)
        if sender and sender != me:
            return sender
        if me is not None and chat.id > 0 and chat.id != me:
            return chat.id ^ me
        return None

    async def chats(request):
        rows = sorted(await client.fetch_chats(), key=lambda c: c.last_event_time or 0, reverse=True)[:100]
        me = getattr(getattr(client.me, "contact", None), "id", None)
        users = await profiles(peer(c, me) for c in rows)
        result = []
        for chat in rows:
            uid = peer(chat, me)
            user = users.get(uid)
            title = (chat.title or "").strip() or display_name(user)
            if not title:
                if chat.type == "DIALOG" and set(chat.participants) == {me} and uid is None:
                    title = "Избранное"
                else:
                    kind = {"CHANNEL": "Канал", "CHAT": "Группа"}.get(chat.type, "Диалог")
                    title = f"{kind} · {str(chat.id)[-5:]}"
            icon = media_url(chat.base_icon_url, chat.base_raw_icon_url) or avatar(user)
            result.append({"id": str(chat.id), "title": title, "avatar": icon})
        return web.json_response(result, headers={"Cache-Control": "no-store"})

    async def messages(request):
        cid = int(request.match_info["chat"])
        before = int(request.match_info.get("before", "0"))
        if before:
            rows = await client.fetch_history(chat_id=cid, backward=31, from_time=before)
            rows = sorted((m for m in rows if m.time and m.time < before), key=lambda m: m.time)[-30:]
        else:
            rows = await client.fetch_history(chat_id=cid, backward=30)
        me = getattr(getattr(client.me, "contact", None), "id", None)
        users = await profiles(m.sender for m in rows if m.sender != me)
        result = []
        pending = []
        for message in sorted(rows, key=lambda m: m.time or 0):
            sender = "Я" if me is not None and message.sender == me else display_name(users.get(message.sender))
            text = message.text
            if not text and kind(message.link) == "FORWARD":
                text = field(message.link.message, "text") or ""
            row = {"id": str(message.id), "sender": sender or "Участник", "text": text,
                   "photos": [], "pictures": [], "bridge": 6, "stamp": message.time,
                   "mine": me is not None and message.sender == me}
            result.append(row)
            for original, item in walk_photos(message):
                task = asyncio.create_task(pictures.resolve(client, cid, original, item))
                pending.append((row, task))
        if pending:
            tasks = [task for _, task in pending]
            try:
                await asyncio.wait(tasks, timeout=7)
            finally:
                for task in tasks:
                    if not task.done():
                        task.cancel()
                await asyncio.gather(*tasks, return_exceptions=True)
            for row, task in pending:
                if task.cancelled() or task.exception():
                    continue
                photo = task.result()
                if photo and photo not in row["pictures"]:
                    row["pictures"].append(photo)
                    if photo["source"]:
                        row["photos"].append(photo["source"])
        for row in result:
            if not row["text"] and not row["pictures"]:
                row["text"] = "Фото недоступно" if any(r is row for r, _ in pending) else "[Вложение]"
        return web.json_response(result, headers={"Cache-Control": "no-store"})

    async def send(request):
        if not allow_send:
            raise web.HTTPForbidden()
        cid = int(request.match_info["chat"])
        try:
            data = await request.json()
            text, op = data["text"], data["operation_id"]
            if not isinstance(text,str) or not text.strip() or len(text)>2000 or not isinstance(op,str) or not re.fullmatch(r"[a-fA-F0-9-]{36}",op):
                raise ValueError
        except (ValueError, KeyError, TypeError):
            raise web.HTTPBadRequest() from None
        row = db.execute("SELECT chat,text,done FROM operations WHERE id=?",(op,)).fetchone()
        if row:
            if row == (cid,text,1): return web.json_response({"ok":True})
            raise web.HTTPConflict()
        # Persist before transmitting. An ambiguous send is never retried automatically.
        db.execute("INSERT INTO operations VALUES (?,?,?,0)",(op,cid,text)); db.commit()
        try:
            result = await client.send_message(chat_id=cid,text=text)
            if result is None: raise RuntimeError()
        except Exception:
            raise web.HTTPConflict() from None
        db.execute("UPDATE operations SET done=1 WHERE id=?",(op,)); db.commit()
        return web.json_response({"ok":True})

    app.router.add_get("/media/{key:[a-f0-9]{32}}/{size:thumb|full}", pictures.serve, name="picture")
    app.router.add_get("/chats", chats)
    app.router.add_get(r"/chats/{chat:-?\d{1,20}}/messages", messages)
    app.router.add_get(r"/chats/{chat:-?\d{1,20}}/messages/before/{before:[1-9]\d{0,14}}", messages)
    app.router.add_post(r"/chats/{chat:-?\d{1,20}}/messages", send)
    return app

async def main():
    os.umask(0o077)
    key = os.environ.get("WATCH_BRIDGE_KEY","")
    if len(key)<32: raise SystemExit("Set WATCH_BRIDGE_KEY (at least 32 random characters)")
    phone = input("Your MAX phone number: ").strip()
    folder = Path.home()/".maxwatch-private"
    folder.mkdir(mode=0o700, exist_ok=True)
    client = Client(phone=phone, work_dir=str(folder), session_name="account.db", password_provider=ConsolePasswordProvider())
    ready = asyncio.Event()
    @client.on_start()
    async def started(client):
        ready.set()
        print("MAX Watch 0.6 connected. Bridge at 127.0.0.1:8765.", flush=True)
    @client.on_disconnect()
    async def disconnected(exc, reconnect, delay):
        ready.clear()
    db = sqlite3.connect(folder/"operations.db")
    runner = web.AppRunner(make_app(client,ready,key,db,os.getenv("WATCH_ALLOW_SEND")=="1"),access_log=None)
    await runner.setup()
    await web.TCPSite(runner,"127.0.0.1",8765).start()
    try:
        await client.start()
    finally:
        ready.clear()
        await runner.cleanup()
        db.close()

if __name__=="__main__":
    asyncio.run(main())
