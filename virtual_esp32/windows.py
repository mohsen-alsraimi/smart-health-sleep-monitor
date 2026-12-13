"""Windows 11 GATT server. Access control stays in the OS and on the phone."""

import asyncio
import time
from winrt.windows.devices.bluetooth import (
    BluetoothAdapter,
    BluetoothLEDevice,
    BluetoothError,
)
from winrt.windows.devices.radios import RadioState
from winrt.windows.devices.bluetooth.genericattributeprofile import (
    GattCharacteristicProperties as Properties,
    GattCommunicationStatus,
    GattLocalCharacteristicParameters,
    GattProtectionLevel,
    GattServiceProvider,
    GattServiceProviderAdvertisingParameters,
    GattServiceProviderAdvertisementStatus as Advertising,
    GattSessionStatus,
    GattWriteOption,
)
from .protocol import SERVICE, DATA, ACK, IDENTITY, RETRY, frames, parse_clock

PROTECTED = GattProtectionLevel.ENCRYPTION_AND_AUTHENTICATION_REQUIRED


class Peripheral:
    def __init__(self, tx, probe=False):
        self.tx = tx
        self.probe = probe
        self.loop = asyncio.get_running_loop()
        self.provider = None
        self.active = None
        self.synced = False
        self.phone = None
        self.subscriber = None
        self.handlers = []
        self.closed = False
        self.lock = asyncio.Lock()

    def listen(self, obj, event, callback):
        token = getattr(obj, "add_" + event)(callback)
        self.handlers.append((obj, event, token, callback))

    async def characteristic(self, uuid, props):
        params = GattLocalCharacteristicParameters()
        params.characteristic_properties = props
        params.read_protection_level = PROTECTED
        params.write_protection_level = PROTECTED
        result = await self.provider.service.create_characteristic_async(uuid, params)
        if result.error != BluetoothError.SUCCESS:
            raise RuntimeError(f"GATT {uuid}: {result.error.name}")
        char = result.characteristic
        if (
            char.uuid != uuid
            or char.characteristic_properties != props
            or char.read_protection_level != PROTECTED
            or char.write_protection_level != PROTECTED
        ):
            raise RuntimeError(
                f"Windows did not apply the required GATT configuration for {uuid}"
            )
        return char

    async def start(self):
        adapter = await BluetoothAdapter.get_default_async()
        if not adapter or not adapter.is_peripheral_role_supported:
            raise RuntimeError("No BLE peripheral adapter")
        radio = await adapter.get_radio_async()
        if not radio or radio.state != RadioState.ON:
            raise RuntimeError("Enable Bluetooth in Windows Settings")
        print("BLE peripheral supported. Radio ON.")
        result = await GattServiceProvider.create_async(SERVICE)
        if result.error != BluetoothError.SUCCESS:
            raise RuntimeError(f"GATT service: {result.error.name}")
        self.provider = result.service_provider
        self.data = await self.characteristic(DATA, Properties.NOTIFY)
        ack = await self.characteristic(ACK, Properties.WRITE)
        identity = await self.characteristic(
            IDENTITY, Properties.READ | Properties.WRITE
        )
        self.listen(identity, "read_requested", self.handler("id"))
        self.listen(identity, "write_requested", self.handler("clock"))
        self.listen(ack, "write_requested", self.handler("ack"))
        self.listen(
            self.data,
            "subscribed_clients_changed",
            lambda *_: self.loop.call_soon_threadsafe(self.refresh),
        )
        print(
            "Verified all three GATT characteristics: encryption + authentication required."
        )
        adv = GattServiceProviderAdvertisingParameters()
        adv.is_discoverable = True
        adv.is_connectable = True
        self.provider.start_advertising(adv)
        for _ in range(100):
            await asyncio.sleep(0.1)
            status = self.provider.advertisement_status
            if status in (
                Advertising.STARTED,
                Advertising.STARTED_WITHOUT_ALL_ADVERTISEMENT_DATA,
            ):
                print(f"TEST service {SERVICE} · {status.name}")
                if status != Advertising.STARTED:
                    print(
                        "Windows omitted advertising data. Verify the UUID is visible before testing."
                    )
                return
        raise RuntimeError(f"Advertising failed: {status.name}")

    def handler(self, kind):
        # WinRT raises callbacks on worker threads. Hold a deferral before
        # returning and serialize all peer and packet state on the event loop.
        def dispatch(_, args):
            hold = args.get_deferral()
            asyncio.run_coroutine_threadsafe(self.request(kind, args, hold), self.loop)

        return dispatch

    async def request(self, kind, args, hold):
        request = None
        try:
            request = await args.get_request_async()
            if not request:
                return
            if self.closed or self.probe:
                request.respond_with_protocol_error(0x08)
                return
            async with self.lock:
                session = args.session
                peer = session.device_id.id
                if not self.tx.allowed(peer) or self.active not in (None, peer):
                    raise PermissionError()
                if kind == "id":
                    phone = await asyncio.wait_for(self.lookup(peer), 8)
                    if not phone or not phone.device_information.pairing.is_paired:
                        raise PermissionError()
                    if self.closed:
                        return
                    if self.phone:
                        self.phone.close()
                    self.phone = phone
                    self.active = peer
                    self.synced = False
                    value = self.tx.serial.encode()
                    if request.offset > len(value):
                        request.respond_with_protocol_error(0x07)
                        return
                    request.respond_with_value(value[request.offset :])
                    print(
                        "Connected · authenticated bonded identity read", self.tx.serial
                    )
                    return
                if (
                    self.active != peer
                    or not self.phone
                    or not self.phone.device_information.pairing.is_paired
                ):
                    raise PermissionError()
                if (
                    request.offset
                    or request.option != GattWriteOption.WRITE_WITH_RESPONSE
                ):
                    request.respond_with_protocol_error(0x06)
                    return
                raw = bytes(request.value)
                if kind == "clock":
                    utc = parse_clock(raw, int(time.time()))
                    self.tx.synchronize(peer, utc, time.monotonic())
                    self.synced = True
                    print(f"TEST UTC synchronized {utc}")
                else:
                    if not self.synced:
                        raise PermissionError()
                    removed = self.tx.acknowledge(raw)
                    print(
                        "TEST ACK",
                        raw.decode(),
                        "accepted" if removed else "deliberately ignored once",
                    )
                request.respond()
        except (ValueError, PermissionError) as exc:
            print(
                "Rejected",
                kind,
                str(exc) or "pair the same phone with authenticated Bluetooth",
            )
            if request:
                request.respond_with_protocol_error(
                    0x08 if isinstance(exc, PermissionError) else 0x0D
                )
        except Exception as exc:
            print(
                "GATT request failed",
                kind,
                type(exc).__name__,
                getattr(exc, "winerror", ""),
            )
            if request:
                try:
                    request.respond_with_protocol_error(0x0E)
                except OSError:
                    pass
        finally:
            hold.complete()

    @staticmethod
    async def lookup(peer):
        return await BluetoothLEDevice.from_id_async(peer)

    def refresh(self):
        if self.closed:
            return
        client = None
        try:
            if (
                self.active
                and self.synced
                and self.phone
                and self.phone.device_information.pairing.is_paired
            ):
                for candidate in self.data.subscribed_clients:
                    s = candidate.session
                    if (
                        s.device_id.id == self.active
                        and s.session_status == GattSessionStatus.ACTIVE
                    ):
                        client = candidate
                        break
        except OSError:
            # The OS can release a session while we enumerate subscriptions.
            client = None
        if client is not None and self.subscriber is None:
            print("Connected · notifications enabled")
            self.tx.next_send = 0
        if client is None and self.subscriber is not None:
            print("Notifications disabled or disconnected · retaining queued packets")
            self.synced = False
        self.subscriber = client

    async def step(self):
        if self.provider.advertisement_status == Advertising.ABORTED:
            raise RuntimeError(
                "Windows stopped advertising. Check Bluetooth and restart."
            )
        now = time.monotonic()
        self.tx.tick(now)
        self.refresh()
        client = self.subscriber
        if client is None:
            return
        item = self.tx.due(now)
        if not item:
            return
        key, payload, attempts = item
        print("BLE TEST", "RETRY" if attempts else "TX", payload.decode(), flush=True)
        for i, part in enumerate(frames(payload)):
            if i == 1 and self.tx.cut:
                self.tx.cut = False
                print("TEST dropped remainder · waiting for retransmission")
                break
            try:
                result = await self.data.notify_value_for_subscribed_client_async(
                    part, client
                )
                if result.status != GattCommunicationStatus.SUCCESS:
                    print("Notification failed", result.status.name)
                    break
            except OSError as exc:
                print("Notification interrupted", exc.winerror)
                break
            await asyncio.sleep(0.035)
        head = self.tx.head()
        if head and head[0] == key:
            self.tx.next_send = time.monotonic() + RETRY[min(attempts, 3)]

    def close(self):
        self.closed = True
        if self.provider:
            self.provider.stop_advertising()
        for obj, event, token, _ in reversed(self.handlers):
            getattr(obj, "remove_" + event)(token)
        self.handlers.clear()
        if self.phone:
            self.phone.close()
