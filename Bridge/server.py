"""Single-owner MAX bridge. Run behind your own HTTPS proxy; no public demo."""
import asyncio
import hmac
import os
import re
import sqlite3
import time
from pathlib import Path
from aiohttp import web
from pymax import Client, ConsolePasswordProvider

def make_app(client, ready, key, db, allow_send=False):
    lock = asyncio.Lock()

    @web.middleware
    async def guard(request, handler):
        if not hmac.compare_digest(request.headers.get("Authorization", "").encode(), ("Bearer " + key).encode()):
            return web.json_response({"error": "Unauthorized"}, status=401)
        if not ready.is_set():
            return web.json_response({"error": "MAX not ready"}, status=503)
        try:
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

    async def chats(request):
        rows = await client.fetch_chats()
        me = getattr(getattr(client.me, "contact", None), "id", None)
        contacts = {getattr(c, "id", None): c for c in (client.contacts or []) if c is not None}
        def title(c):
            if c.title:
                return c.title
            for uid in (c.participants or {}):
                if uid == me: continue
                contact = contacts.get(uid)
                for name in getattr(contact, "names", []) or []:
                    result = " ".join(str(x) for x in (getattr(name,"first_name",None),getattr(name,"last_name",None)) if x)
                    if result: return result
            return "Диалог " + str(c.id)
        return web.json_response([{"id": str(c.id), "title": title(c)} for c in sorted(rows, key=lambda x: x.last_event_time or 0, reverse=True)[:100]])

    async def messages(request):
        cid = int(request.match_info["chat"])
        rows = await client.fetch_history(chat_id=cid, backward=30)
        me = getattr(getattr(client.me,"contact",None),"id",None)
        return web.json_response([{"id":str(m.id),"sender":"Я" if m.sender == me else ("Участник " + str(m.sender or "")), "text":m.text or "[Вложение]"} for m in sorted(rows, key=lambda m: m.time or 0)])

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

    app.router.add_get("/chats", chats)
    app.router.add_get(r"/chats/{chat:-?\d{1,20}}/messages", messages)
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
        print("MAX connected. Bridge at 127.0.0.1:8765.", flush=True)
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
