import asyncio
import json
import socket
import tempfile
import unittest
from pathlib import Path
from threading import Event
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit

from drivelink_receiver import wire
from drivelink_receiver.configuration import LOOPBACK, ListenerConfig
from drivelink_receiver.demo_client import pinned_connect
from drivelink_receiver.network import Receiver
from drivelink_receiver.pairing import PairingAuthority, QR_LIFETIME, TRUST_LIFETIME

FIXTURE = json.loads((Path(__file__).resolve().parents[2] / 'protocol/fixtures/pairing-v1.json').read_text())


class PairingTests(unittest.TestCase):
    def test_qr_matches_fixture_and_expires_or_is_consumed(self):
        instant = 0
        pairing = PairingAuthority(clock=lambda: instant)
        with patch('drivelink_receiver.pairing.secrets.token_hex', return_value=FIXTURE['token']):
            qr = pairing.issue(FIXTURE['host'], FIXTURE['port'], FIXTURE['pin'])
        self.assertEqual(qr, FIXTURE['qr'])
        self.assertEqual(pairing.offer_seconds_remaining(), QR_LIFETIME)
        instant = QR_LIFETIME - 1
        self.assertEqual(pairing.offer_seconds_remaining(), 1)
        self.assertTrue(pairing.use_offer(FIXTURE['token'], consume=False))
        instant += 1
        self.assertEqual(pairing.offer_seconds_remaining(), 0)
        self.assertFalse(pairing.use_offer(FIXTURE['token'], consume=True))
        first = parse_qs(urlsplit(pairing.issue(FIXTURE['host'], FIXTURE['port'], FIXTURE['pin'])).query)['token'][0]
        second = parse_qs(urlsplit(pairing.issue(FIXTURE['host'], FIXTURE['port'], FIXTURE['pin'])).query)['token'][0]
        self.assertFalse(pairing.use_offer(first, consume=True))
        self.assertTrue(pairing.use_offer(second, consume=True))
        self.assertIsNone(pairing.offer_seconds_remaining())
        self.assertFalse(pairing.use_offer(second, consume=True))

    def test_trust_expires_and_new_authority_cannot_accept_it(self):
        now = 100
        pairing = PairingAuthority(wall_clock=lambda: now)
        token = pairing.trust()
        self.assertTrue(pairing.accepts(token))
        self.assertFalse(PairingAuthority(wall_clock=lambda: now).accepts(token))
        now += TRUST_LIFETIME + 1
        self.assertFalse(pairing.accepts(token))


class TrustedConnectionTests(unittest.IsolatedAsyncioTestCase):
    async def test_discovery_port_conflict_keeps_control_pairing_available(self):
        with tempfile.TemporaryDirectory() as folder, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as busy:
            busy.bind((LOOPBACK, 0))
            config = ListenerConfig(0, 0, discovery_port=busy.getsockname()[1])
            receiver = Receiver(config, settings=Path(folder))
            reply = await self._pair(receiver, {"code": receiver.identity.code})
            self.assertEqual(reply["type"], "welcome")
            self.assertIsNone(receiver.discovery_port)

    async def test_qr_and_resume_across_receiver_restart_over_tls(self):
        with tempfile.TemporaryDirectory() as folder:
            settings = Path(folder)
            config = ListenerConfig(0, 0, discovery_port=0)
            first = Receiver(config, settings=settings)
            qr = first.pairing.issue(FIXTURE['host'], FIXTURE['port'], first.identity.fingerprint)
            token = parse_qs(urlsplit(qr).query)['token'][0]
            reply = await self._pair(first, {'pairing_token': token, 'remember': True})
            self.assertEqual(reply['type'], 'welcome')
            second = Receiver(config, settings=settings)
            self.assertEqual(second.identity.fingerprint, first.identity.fingerprint)
            self.assertNotEqual(second.identity.code, first.identity.code)
            reply2 = await self._pair(second, {'resume': reply['resume']})
            self.assertEqual(reply2['type'], 'welcome')
            self.assertNotEqual(reply2['session'], reply['session'])
            reused = await self._pair(Receiver(config, settings=settings), {'pairing_token': token})
            self.assertEqual(reused, {'type': 'error', 'reason': 'invalid or expired QR token'})

    async def _pair(self, receiver, credentials):
        stop = Event()
        task = asyncio.create_task(receiver.run(stop))
        try:
            async with asyncio.timeout(5):
                while receiver.tcp_port is None:
                    await asyncio.sleep(.01)
                reader, writer = await pinned_connect(LOOPBACK, receiver.tcp_port, receiver.identity.fingerprint)
                try:
                    writer.write(wire.encode({'type': 'hello', 'version': 2, 'name': 'Pairing test', **credentials}))
                    return wire.decode(await reader.readline())
                finally:
                    writer.close()
                    await writer.wait_closed()
        finally:
            stop.set()
            await task
