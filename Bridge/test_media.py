import asyncio
import sqlite3
import unittest
from types import SimpleNamespace
from aiohttp.test_utils import TestClient, TestServer
from pymax.types.domain.chat import Chat
from pymax.types.domain.user import User
from pymax.types.domain.message import Message
from server import make_app


class Sample:
    me = SimpleNamespace(contact=User(id=11))
    contacts = [User(id=21, names=[{"name":"Ирина"}], baseUrl="https://example.org/i.jpg")]

    async def get_users(self, ids):
        return [User(id=22, names=[{"firstName":"Иван","lastName":"Лесной"}],
                     baseRawUrl="https://example.org/avatar.jpg")] if 22 in ids else []

    async def fetch_chats(self):
        def chat(cid, kind, **data):
            return Chat(id=cid, type=kind, status="ACTIVE", owner=11, **data)
        return [chat(30,"DIALOG",participants={"11":1,"21":1}),
                chat(29,"DIALOG"),
                chat(-50,"CHAT",title="Друзья",baseIconUrl="https://example.org/group.jpg"),
                chat(-57,"CHANNEL",title="Новости",baseIconUrl="file:///ignored")]

    async def fetch_history(self, chat_id, backward):
        def photo(i):
            return {"_type":"PHOTO","baseUrl":f"https://example.org/{i}.jpg",
                    "height":300,"width":200,"photoId":i,"photoToken":"test"}
        return [Message(id=3, sender=11, time=30, type="USER", text="Текст"),
                Message(id=2, sender=22, time=20, type="USER", attaches=[photo(3)]),
                Message(id=1, sender=21, time=10, type="USER", text="Отпуск", attaches=[photo(1),photo(2)])]


class MediaTests(unittest.IsolatedAsyncioTestCase):
    async def test_bridge(self):
        ready=asyncio.Event()
        ready.set()
        sample=Sample()
        db=sqlite3.connect(":memory:")
        self.addCleanup(db.close)
        app=make_app(sample,ready,"test",db)
        async with TestClient(TestServer(app)) as client:
            headers={"Authorization":"Bearer test"}
            self.assertEqual((await client.get("/chats")).status,401)
            rows=await (await client.get("/chats",headers=headers)).json()
            self.assertEqual([r["title"] for r in rows],["Ирина","Иван Лесной","Друзья","Новости"])
            self.assertEqual([r["avatar"] for r in rows],["https://example.org/i.jpg","https://example.org/avatar.jpg","https://example.org/group.jpg",None])
            rows=await (await client.get("/chats/-50/messages",headers=headers)).json()
            self.assertEqual([r["sender"] for r in rows],["Ирина","Иван Лесной","Я"])
            self.assertEqual([r["text"] for r in rows],["Отпуск","","Текст"])
            self.assertEqual([len(r["photos"]) for r in rows],[2,1,0])
            self.assertEqual((await client.post("/chats/-50/messages",headers=headers)).status,403)
            async def fail(ids):
                raise TimeoutError
            sample.get_users=fail
            rows=await (await client.get("/chats",headers=headers)).json()
            self.assertEqual(len(rows),4)
            self.assertEqual(rows[0]["title"],"Ирина")


if __name__=="__main__":
    unittest.main()
