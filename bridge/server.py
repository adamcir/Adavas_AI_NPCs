"""GMod AI worker or standalone protocol v1 connectivity probe."""
import argparse
import asyncio
import json
import struct
import time
from pathlib import Path

MAX_FRAME = 16 * 1024 * 1024


def reply(data):
    message = json.loads(data.decode("utf-8"))
    if not isinstance(message, dict) or message.get("protocol_version") != 1:
        raise ValueError("unsupported protocol")
    if message.get("type") not in ("hello", "heartbeat") or message.get("payload") not in ({}, []):
        raise ValueError("unsupported request")
    for key in ("request_id", "npc_id"):
        if not isinstance(message.get(key), str) or not 1 <= len(message[key]) <= 64:
            raise ValueError(key)
    if type(message.get("timestamp")) is not int or abs(time.time() - message["timestamp"]) > 30:
        raise ValueError("stale request")
    message["timestamp"] = int(time.time())
    message["payload"] = {"status": "ok"}
    data = json.dumps(message, ensure_ascii=False).encode()
    return struct.pack(">I", len(data)) + data


async def handle(reader, writer):
    try:
        header = await asyncio.wait_for(reader.readexactly(4), 2)
        size, = struct.unpack(">I", header)
        if 0 < size <= MAX_FRAME:
            data = await asyncio.wait_for(reader.readexactly(size), 2)
            writer.write(reply(data))
            await asyncio.wait_for(writer.drain(), 2)
    except (ValueError, RecursionError, asyncio.TimeoutError, OSError, asyncio.IncompleteReadError):
        pass
    finally:
        writer.close()


async def main():
    server = await asyncio.start_server(handle, "127.0.0.1", 28745)
    async with server:
        print("AdavaAI bridge v1 listening on 127.0.0.1:28745")
        await server.serve_forever()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", type=Path, help="GMod folder for local AI decisions")
    parser.add_argument("--model", default="llama3.2")
    args = parser.parse_args()
    try:
        if args.game:
            from ai import run
            run(args.game, args.model)
        else:
            asyncio.run(main())
    except KeyboardInterrupt:
        pass
