# SPDX-License-Identifier: Apache-2.0
"""Recenter from a physical joystick / throttle button (Linux evdev).

config.json: "recenter_button": {"vendor": "0738", "product": "a221", "code": 719}
The device is only read, never grabbed, so games keep receiving the button. Unplugging and
replugging is handled. The section is read at start: restart MousePods after changing it.
"""
import logging
import select
import threading

log = logging.getLogger("airpods-mouse")
RESCAN_S = 3.0


def parse(section):
    """(vendor, product, code), or None when unset or invalid."""
    try:
        return int(section["vendor"], 16), int(section["product"], 16), int(section["code"])
    except (KeyError, TypeError, ValueError):
        return None


def find_device(vendor, product, code):
    import evdev
    for path in evdev.list_devices():
        try:
            d = evdev.InputDevice(path)
        except OSError:
            continue
        if (d.info.vendor, d.info.product) == (vendor, product) and code in d.capabilities().get(evdev.ecodes.EV_KEY, []):
            return d
        d.close()
    return None


class RecenterButton(threading.Thread):
    def __init__(self, section, on_press, find=find_device):
        super().__init__(daemon=True, name="recenter-button")
        self.spec, self.on_press, self.find = parse(section), on_press, find
        self.stopping = threading.Event()

    def run(self):
        while self.spec and not self.stopping.is_set():
            dev = None
            try:
                dev = self.find(*self.spec)
                if dev is not None:
                    log.info("Recenter button ready on %s", dev.name)
                    self.listen(dev)
            except OSError as e:
                log.info("Recenter button device lost (%s)", e)
            finally:
                if dev is not None:
                    dev.close()
            self.stopping.wait(RESCAN_S)

    def listen(self, dev):
        while not self.stopping.is_set():
            if not select.select([dev], [], [], 0.5)[0]:
                continue
            for ev in dev.read():
                if ev.type == 1 and ev.code == self.spec[2] and ev.value == 1:      # EV_KEY, press only
                    self.on_press()

    def stop(self):
        self.stopping.set()
