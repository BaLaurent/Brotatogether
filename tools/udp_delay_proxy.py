#!/usr/bin/env python3
"""UDP proxy that adds a fixed one-way delay (and optional random loss), to play the box E2E at
internet-like latency.

Usage: udp_delay_proxy.py LISTEN_PORT TARGET_HOST:TARGET_PORT DELAY_MS [LOSS_PCT]
Each client address gets its own upstream socket; packets in both directions wait DELAY_MS, and
each datagram is dropped with probability LOSS_PCT/100 (a fragmented snapshot loses more).
"""
import asyncio
import random
import sys


class Upstream(asyncio.DatagramProtocol):
    def __init__(self, front, client_addr):
        self.front, self.client_addr = front, client_addr

    def connection_made(self, transport):
        self.transport = transport

    def datagram_received(self, data, _addr):
        self.front.later(self.front.transport.sendto, data, self.client_addr)


class Front(asyncio.DatagramProtocol):
    def __init__(self, target, delay, loss):
        self.target, self.delay, self.loss, self.upstreams = target, delay, loss, {}

    def connection_made(self, transport):
        self.transport = transport

    def later(self, send, *args):
        if random.random() >= self.loss:
            asyncio.get_running_loop().call_later(self.delay, send, *args)

    def datagram_received(self, data, addr):
        asyncio.get_running_loop().create_task(self._forward(data, addr))

    async def _forward(self, data, addr):
        up = self.upstreams.get(addr)
        if up is None:
            loop = asyncio.get_running_loop()
            up, _ = await loop.create_datagram_endpoint(
                lambda: Upstream(self, addr), remote_addr=self.target)
            self.upstreams[addr] = up
        self.later(up.sendto, data)


async def main() -> None:
    listen_port = int(sys.argv[1])
    host, port = sys.argv[2].rsplit(":", 1)
    delay = float(sys.argv[3]) / 1000.0
    loss = float(sys.argv[4]) / 100.0 if len(sys.argv) > 4 else 0.0
    loop = asyncio.get_running_loop()
    await loop.create_datagram_endpoint(
        lambda: Front((host, int(port)), delay, loss), local_addr=("127.0.0.1", listen_port))
    print(f"PROXY 127.0.0.1:{listen_port} -> {host}:{port} delay={sys.argv[3]}ms loss={loss * 100:g}%", flush=True)
    await asyncio.Event().wait()


if __name__ == "__main__":
    asyncio.run(main())
