"""Exercise WinRT handler decisions with simulated requests, no phone required."""

import asyncio
import time
from types import SimpleNamespace as Object
from unittest.mock import AsyncMock, Mock
import pytest

pytest.importorskip("winrt.windows.devices.bluetooth.genericattributeprofile")
from virtual_esp32.__main__ import control
from virtual_esp32.windows import (
    Peripheral,
    GattWriteOption,
    GattSessionStatus,
    Advertising,
    GattCommunicationStatus,
)
from virtual_esp32.protocol import Transmitter, frames


def test_protected_access_and_delivery(tmp_path):
    async def exercise():
        tx = Transmitter(tmp_path / "gatt.sqlite")
        server = Peripheral(tx)
        server.provider = Object(
            advertisement_status=Advertising.STARTED, stop_advertising=Mock()
        )
        session = Object(
            device_id=Object(id="test-phone"), session_status=GattSessionStatus.ACTIVE
        )
        other = Object(
            device_id=Object(id="wrong-phone"), session_status=GattSessionStatus.ACTIVE
        )
        target = Object(session=session)
        notify = AsyncMock(return_value=Object(status=GattCommunicationStatus.SUCCESS))
        server.data = Object(
            subscribed_clients=[Object(session=other), target],
            notify_value_for_subscribed_client_async=notify,
        )
        pairing = Object(is_paired=False)
        server.lookup = AsyncMock(
            return_value=Object(
                device_information=Object(pairing=pairing), close=Mock()
            )
        )

        async def invoke(kind, value=b"", owner=session):
            request = Mock(
                offset=0, option=GattWriteOption.WRITE_WITH_RESPONSE, value=value
            )
            args = Object(
                session=owner, get_request_async=AsyncMock(return_value=request)
            )
            hold = Mock()
            await server.request(kind, args, hold)
            hold.complete.assert_called_once()
            return request

        try:
            control(tx, "p")
            assert not tx.running
            control(tx, "s")
            before = await invoke("id")
            before.respond_with_protocol_error.assert_called_once_with(8)
            before.respond_with_value.assert_not_called()
            pairing.is_paired = True
            read = await invoke("id")
            read.respond_with_value.assert_called_once_with(tx.serial.encode())
            await server.step()
            notify.assert_not_awaited()
            utc = str(int(time.time())).encode()
            wrong = await invoke("clock", utc, other)
            wrong.respond_with_protocol_error.assert_called_once_with(8)
            bad = await invoke("clock", b"yesterday")
            bad.respond_with_protocol_error.assert_called_once_with(13)
            clock = await invoke("clock", utc)
            clock.respond.assert_called_once()
            control(tx, "i")
            await server.step()
            assert notify.await_count == 1
            key, payload, _ = tx.head()
            notify.reset_mock()
            tx.next_send = 0
            await server.step()
            assert [call.args for call in notify.await_args_list] == [
                (part, target) for part in frames(payload)
            ]
            unauthorized = await invoke("ack", key.encode(), other)
            unauthorized.respond_with_protocol_error.assert_called_once_with(8)
            control(tx, "r")
            await invoke("ack", key.encode())
            assert tx.head()[0] == key
            tx.next_send = 0
            await server.step()
            ack = await invoke("ack", key.encode())
            ack.respond.assert_called_once()
            assert tx.head() is None
            session.session_status = GattSessionStatus.CLOSED
            server.refresh()
            assert not server.synced and server.subscriber is None
            assert control(tx, "d") == 42
            assert control(tx, "q") == 0
        finally:
            server.close()
            tx.db.close()

    asyncio.run(exercise())
