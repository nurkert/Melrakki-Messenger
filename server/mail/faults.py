# SPDX-License-Identifier: AGPL-3.0-or-later
"""Servers that misbehave on purpose. serve.py opens them; a test describes them in JSON.

A listener is either a proxy to a real server or follows a script:

  {"to": "imaps", ...}       passes everything on, but
      "cutDown": n           ends the connection after n bytes to the client; with "cutUp" to the server
      "how": "reset"         ends it without saying goodbye ("close" is the default); "stall" stays silent instead
      "piece": n             hands on at most n bytes at a time, "wait" seconds apart
      "muteOn": text         passes on a command with this text, and then nothing comes back any more
      "cutOn": text          ends the connection instead of passing such a command on
      "hides": pattern       leaves out of every answer what fits to it, such as where a copy went
      "delay": s             holds every answer back for s seconds
      "slowUp": s            takes at most 64 KB from the client every s seconds
  {"script": [...], ...}     plays a server
      "greeting": actions    what it does first
      "script": [[pattern, actions], ...]   the first pattern found in a line the client sends decides

An action is a text to send, in which {tag} is the first word of the client's line, or one of
  {"repeat": text, "times": n}   without "times" it never ends
  {"numbers": text, "times": n}  the same with {n} counted up
  {"sleep": s}  {"close": true}  {"reset": true}  {"tls": true, "also": text}

"tls" says how a listener begins: "good" (the default), "wrongName", "expired", "stranger", "old", null for
none, or "names:imap.example.org,mail.example.org" for a good certificate with exactly these names. Whatever a client sends is kept in the record of the connection, so that a test can show that
nothing was said to a server that may not be trusted.
"""
import asyncio
import re
import socket
import ssl
import struct

KEPT = 20_000


class Listener:
    """One port and what happens to those who connect to it."""

    def __init__(self, plan, targets, contexts, trusted):
        self.plan, self.targets, self.contexts, self.trusted = plan, targets, contexts, trusted
        self.records, self.server, self.tasks = [], None, set()

    async def open(self, port):
        context = self.contexts[self.plan.get("tls", "good")]
        self.server = await asyncio.start_server(self.meet, "127.0.0.1", port, ssl=context, limit=2 ** 20)
        return self.server.sockets[0].getsockname()[1]

    async def shut(self):
        self.server.close()
        await self.cut()

    async def cut(self):
        """Ends the connections that are open now, as a lost network does."""
        for task in list(self.tasks):
            task.cancel()

    async def meet(self, reader, writer):
        task = asyncio.current_task()
        self.tasks.add(task)
        record = {"sent": 0, "received": 0, "heard": "", "done": False}
        self.records.append(record)
        plan = self.plan  # A later change is for later connections.
        try:
            await (self.play if "script" in plan or "greeting" in plan else self.pass_on)(plan, reader, writer, record)
        except (OSError, asyncio.IncompleteReadError, asyncio.LimitOverrunError, ssl.SSLError, ValueError) as error:
            record["error"] = type(error).__name__
        except asyncio.CancelledError:
            pass
        finally:
            record["done"] = True
            self.tasks.discard(task)
            writer.transport.abort()

    async def send(self, writer, record, data):
        writer.write(data)
        await writer.drain()
        # drain() may not pause at all. Without a turn for the others, an answer without an end would never learn
        # that nobody is there any more, and nothing else would run (seen with Python 3.12.3).
        await asyncio.sleep(0)
        if writer.transport.is_closing():
            raise ConnectionResetError
        record["sent"] += len(data)

    @staticmethod
    def hear(record, data):
        record["received"] += len(data)
        if len(record["heard"]) < KEPT:
            record["heard"] += data.decode("latin-1")

    @staticmethod
    def reset(writer):
        writer.get_extra_info("socket").setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
        writer.transport.abort()

    # The proxy

    async def pass_on(self, plan, reader, writer, record):
        host, port, inner = self.targets[plan["to"]]
        away_reader, away_writer = await asyncio.open_connection(
            host, port, ssl=self.trusted if inner else None, server_hostname="localhost" if inner else None)
        try:
            ways = [asyncio.create_task(self.carry(plan, reader, away_writer, record, "Up", writer)),
                    asyncio.create_task(self.carry(plan, away_reader, writer, record, "Down", writer))]
            try:
                await asyncio.wait(ways, return_when=asyncio.FIRST_COMPLETED)
            finally:
                for way in ways:
                    way.cancel()
                await asyncio.gather(*ways, return_exceptions=True)
        finally:
            away_writer.transport.abort()

    async def carry(self, plan, source, target, record, way, client):
        left = plan.get("cut" + way)
        piece = plan.get("piece") or 65536
        while data := await source.read(piece):
            if way == "Down" and plan.get("delay"):
                await asyncio.sleep(plan["delay"])
            if way == "Up":
                self.hear(record, data)
                if plan.get("cutOn", "\n\n").encode() in data:
                    record["cut"] = way
                    self.reset(client)
                    return
                if plan.get("muteOn", "\n\n").encode() in data:
                    record["muted"] = True
            elif record.get("muted"):
                continue
            if left is not None and len(data) >= left:
                target.write(data[:left])
                await target.drain()
                record["cut"] = way
                if plan.get("how") == "stall":
                    await asyncio.sleep(3600)
                elif plan.get("how") == "reset":
                    self.reset(client)
                else:
                    client.close()
                    await asyncio.sleep(.05)
                return
            left = left and left - len(data)
            if way == "Down" and plan.get("hides"):
                data = re.sub(plan["hides"].encode(), b"", data)
            target.write(data)
            await target.drain()
            if way == "Up" and plan.get("slowUp"):
                await asyncio.sleep(plan["slowUp"])
            if way == "Down":
                record["sent"] += len(data)
                if plan.get("wait"):
                    await asyncio.sleep(plan["wait"])

    # The script

    async def play(self, plan, reader, writer, record):
        await self.act(plan.get("greeting", []), "*", reader, writer, record)
        while line := await reader.readline():
            self.hear(record, line)
            text = line.decode("latin-1").rstrip("\r\n")
            for pattern, actions in plan.get("script", []):
                if re.search(pattern, text, re.I):
                    await self.act(actions, text.partition(" ")[0], reader, writer, record)
                    break

    async def act(self, actions, tag, reader, writer, record):
        for action in actions if isinstance(actions, list) else [actions]:
            if isinstance(action, str):
                await self.send(writer, record, action.replace("{tag}", tag).encode())
            elif "repeat" in action or "numbers" in action:
                await self.flood(action, writer, record)
            elif "sleep" in action:
                await asyncio.sleep(action["sleep"])
            elif "tls" in action:
                # "also" is what a man in the middle adds before the encryption begins.
                await self.send(writer, record, (action.get("start", "") + action.get("also", "")).replace("{tag}", tag).encode())
                await writer.start_tls(self.contexts[action["tls"] if isinstance(action["tls"], str) else "good"])
            elif action.get("reset"):
                self.reset(writer)
                raise ConnectionResetError
            elif action.get("close"):
                writer.close()
                await writer.wait_closed()
                raise ConnectionResetError

    async def flood(self, action, writer, record):
        times, sent = action.get("times"), 0
        text = action.get("repeat", action.get("numbers"))
        whole = "numbers" not in action
        while times is None or sent < times:
            many = max(1, 32768 // max(1, len(text)))
            if times is not None:
                many = min(many, times - sent)
            data = text * many if whole else "".join(text.replace("{n}", str(sent + i + 1)) for i in range(many))
            await self.send(writer, record, data.encode())
            sent += many
