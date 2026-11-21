#!/usr/bin/env python3
"""Daemon checks with a fake Telegram client: no network, no account. Run: /usr/bin/python3 tests/check_daemon.py

What the panel's polling may cost Telegram: the liveness ping nothing, status one get_me per
ten minutes, dialogs one fetch per ten seconds, and a message change always shows on the next load.
"""
import asyncio, os, sys, tempfile, time

tmp = tempfile.TemporaryDirectory()
os.environ["HOME"] = os.environ["XDG_RUNTIME_DIR"] = tmp.name   # the module makes its folders under these
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import omargram_daemon as od


class FakeClient:
    def __init__(self):
        self.calls = []

    def is_connected(self):
        return True

    async def is_user_authorized(self):
        return True

    async def get_me(self):
        self.calls.append("get_me")
        return type("Me", (), {"id": 1, "first_name": "Test", "last_name": "", "username": "t", "phone": ""})()

    async def get_dialogs(self, limit=40):
        self.calls.append("get_dialogs")
        return []


def daemon():
    d = od.OmarGramDaemon.__new__(od.OmarGramDaemon)
    d.client = FakeClient()
    d.dialogs_cache, d.unread_total, d.cached_avatars = [], 0, {}
    d.pinned_cache, d.messages_cache = {}, {}

    async def no_avatar(entity):
        return ""
    d.get_chat_avatar = no_avatar
    return d


async def main():
    d = daemon()

    # 1. The liveness probe touches nothing in Telegram
    assert await d.execute_command({"action": "ping"}) == {"success": True, "running": True}
    assert d.client.calls == []

    # 2. Status asks Telegram for the account once, then answers from memory
    for _ in range(5):
        st = await d.execute_command({"action": "status"})
        assert st["authorized"] and st["user"]["name"] == "Test"
    assert d.client.calls.count("get_me") == 1, d.client.calls

    # 3. Dialogs are fetched once per ten seconds; events refresh them in between
    for _ in range(4):
        assert (await d.execute_command({"action": "dialogs", "limit": 40}))["success"]
    assert d.client.calls.count("get_dialogs") == 1, d.client.calls
    d._dialogs_fetched = (time.time() - 11, 40)
    await d.execute_command({"action": "dialogs", "limit": 40})
    assert d.client.calls.count("get_dialogs") == 2
    await d.execute_command({"action": "dialogs", "limit": 20})     # another limit is not the cache
    assert d.client.calls.count("get_dialogs") == 3

    # 4. Messages: a fresh cache answers the poll, a change to the chat empties it
    loads = []

    async def get_messages(chat_id, lim, topic_id=None):
        loads.append(chat_id)
        return [{"id": len(loads), "text": "m"}]
    d.get_messages_for_chat = get_messages
    d.pinned_cache[5] = []
    for _ in range(3):
        await d.execute_command({"action": "messages", "chat_id": "5", "limit": 50})
    assert len(loads) == 1, loads

    async def fake_send(cmd):
        return {"success": True}
    real = d._execute_command

    async def routed(cmd):
        return await fake_send(cmd) if cmd["action"] == "send" else await real(cmd)
    d._execute_command = routed
    await d.execute_command({"action": "send", "chat_id": "5", "text": "hi"})
    await d.execute_command({"action": "messages", "chat_id": "5", "limit": 50})
    assert len(loads) == 2, "a send must not be followed by the cached chat"


asyncio.run(main())

# 5. Where a send lands: a quoted message first, else the topic; General (1) takes no reply
assert od.reply_target(None, None) is None
assert od.reply_target(None, "57") == 57              # topic 57 of a forum
assert od.reply_target("", "1") is None               # General: replying to message 1 is wrong
assert od.reply_target("903", "57") == 903            # a reply inside topic 57
assert od.reply_target("903", "1") == 903
assert od.reply_target("abc", "x") is None
print("ok: ping, status, dialogs and messages caching, send targets")
