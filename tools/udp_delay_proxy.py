#!/usr/bin/env python3
"""UDP proxy that adds a fixed one-way delay, to play the box E2E at internet-like latency.

Usage: udp_delay_proxy.py LISTEN_PORT TARGET_HOST:TARGET_PORT DELAY_MS
Each client address gets its own upstream socket; packets in both directions wait DELAY_MS.
"""
import asyncio
import sys


class Upstream(asyncio.DatagramProtocol):
    def __init__(self, front, client_addr, delay):
        self.front, self.client_addr, self.delay = front, client_addr, delay

    def connection_made(self, transport):
        self.transport = transport

    def datagram_received(self, data, _addr):
        loop = asyncio.get_running_loop()
        loop.call_later(self.delay, self.front.transport.sendto, data, self.client_addr)


class Front(asyncio.DatagramProtocol):
    def __init__(self, target, delay):
        self.target, self.delay, self.upstreams = target, delay, {}

    def connection_made(self, transport):
        self.transport = transport

    def datagram_received(self, data, addr):
        asyncio.get_running_loop().create_task(self._forward(data, addr))

    async def _forward(self, data, addr):
        up = self.upstreams.get(addr)
        if up is None:
            loop = asyncio.get_running_loop()
            up, _ = await loop.create_datagram_endpoint(
                lambda: Upstream(self, addr, self.delay), remote_addr=self.target)
            self.upstreams[addr] = up
        asyncio.get_running_loop().call_later(self.delay, up.sendto, data)


async def main() -> None:
    listen_port = int(sys.argv[1])
    host, port = sys.argv[2].rsplit(":", 1)
    delay = float(sys.argv[3]) / 1000.0
    loop = asyncio.get_running_loop()
    await loop.create_datagram_endpoint(
        lambda: Front((host, int(port)), delay), local_addr=("127.0.0.1", listen_port))
    print(f"PROXY 127.0.0.1:{listen_port} -> {host}:{port} delay={sys.argv[3]}ms", flush=True)
    await asyncio.Event().wait()


if __name__ == "__main__":
    asyncio.run(main())
