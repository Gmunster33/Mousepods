# SPDX-License-Identifier: Apache-2.0
"""Head-tracking-only mode, dropout handling, joystick curves and the local page's hardening."""
import http.client
import json
import os
import struct
import sys
import tempfile
import time
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import airpods_mouse_controller as m  # noqa: E402
import mousepods_web as web  # noqa: E402
import opentrack_out as ot  # noqa: E402
import sim_joystick as sj  # noqa: E402


class RecenterButtonTest(unittest.TestCase):
    def test_only_the_chosen_press_recenters(self):
        import recenter_button as rb
        from types import SimpleNamespace as Ev
        r, w = os.pipe()
        self.addCleanup(os.close, r)
        self.addCleanup(os.close, w)
        os.write(w, b"x")
        hits, t = [], None

        class Dev:
            def fileno(self):
                return r

            def read(self):
                os.read(r, 1)
                t.stop()
                return [Ev(type=1, code=719, value=v) for v in (1, 2, 0)] + [Ev(type=1, code=700, value=1),
                                                                            Ev(type=3, code=719, value=1)]
        t = rb.RecenterButton({"vendor": "0738", "product": "a221", "code": 719}, lambda: hits.append(1))
        t.listen(Dev())
        self.assertEqual(hits, [1])

    def test_unset_or_bad_config_is_off(self):
        import recenter_button as rb
        for bad in (None, {}, {"vendor": "", "product": "", "code": 0}, {"vendor": "zz", "product": "1", "code": 1}):
            self.assertIsNone(rb.parse(bad))


class Joy:
    name, writes = "fake", 0

    def __init__(self):
        self.poses = []

    def write(self, pose):
        self.poses.append(pose)

    def close(self):
        pass


class Dropout(unittest.TestCase):
    def out(self, **cfg):
        o = ot.OpenTrackOutput(cfg, udp=False)
        self.addCleanup(o.sender.close)
        o.joystick, o.pose, o.last_feed = Joy(), (0, 0, 0, 90.0, 20.0, 0), 100.0
        return o

    def run_to(self, o, t0, t1):
        for i in range(int((t1 - t0) * 100) + 1):
            o.tick(t0 + i / 100)
        return o.joystick.poses[-1][3]

    def test_centres_smoothly_and_comes_back(self):
        o = self.out()
        self.assertEqual(self.run_to(o, 100.0, 100.7), 90.0)
        self.assertEqual(self.run_to(o, 100.71, 102.0), 0.0)
        yaws = [p[3] for p in o.joystick.poses]
        self.assertLess(max(abs(a - b) for a, b in zip(yaws, yaws[1:])), 5.0)       # no jump
        o.last_feed = 103.0
        self.assertEqual(self.run_to(o, 103.0, 103.6), 90.0)

    def test_zero_keeps_the_last_pose(self):
        self.assertEqual(self.run_to(self.out(dropout_center_s=0.0), 100.0, 110.0), 90.0)


class Curves(unittest.TestCase):
    def test_default_is_unchanged(self):
        for v in (-200, -45.5, 0, 12.3, 90):
            self.assertEqual(sj.axis_value(sj.shape(v, 180.0), 180.0), sj.axis_value(v, 180.0))

    def test_curve_and_dead_zone(self):
        self.assertEqual(sj.shape(1.9, 60, 1.5, 2), 0)
        self.assertAlmostEqual(sj.shape(60, 60, 1.5, 2), 60)
        self.assertAlmostEqual(sj.shape(-60, 60, 1.5, 2), -60)
        self.assertLess(sj.shape(20, 60, 1.5), 20)
        vals = [sj.shape(d / 10, 60, 2, 3) for d in range(-700, 701)]
        self.assertEqual(vals, sorted(vals))
        self.assertEqual(sj.sanitize({"curve_yaw": 9, "deadzone_deg": -1}), {"curve_yaw": 3.0, "deadzone_deg": 0.0})


class Packets(unittest.TestCase):
    def test_varint_in_place_of_motion_block_is_ignored(self):
        body = bytes([0x3A, 4, 0x08, 0x10, 0x18, 0x05])        # field 3 as a number, not bytes
        self.assertEqual(m.motion_blocks(m.WX_PREFIX + struct.pack("<H", len(body)) + body), [])

    def test_loop_survives_a_packet_that_raises(self):
        """run() drops the bad packet, handles the next one, then quits normally."""
        import socket
        a, b = socket.socketpair(socket.AF_UNIX, socket.SOCK_SEQPACKET)
        ctrl, _peer = socket.socketpair(socket.AF_UNIX, socket.SOCK_DGRAM)
        self.addCleanup(_peer.close)
        self.addCleanup(b.close)
        seen = []

        def connect(client):
            client.sock, client.pid = a, "200e"

        def on_packet(ctl, pkt, aap):
            seen.append((pkt, ctl.head_only, ctl.joystick_forced, type(ctl.ptr).__name__))
            if pkt == b"bad":
                raise TypeError("boom")
            raise KeyboardInterrupt
        cfg = m.load_config("/nonexistent.json")
        cfg["notifications"] = cfg["headsets"]["enabled"] = False
        b.send(b"bad"), b.send(b"good")
        with mock.patch.object(m, "open_ctrl_socket", return_value=ctrl), \
                mock.patch.object(m.AAPClient, "connect", connect), \
                mock.patch.object(m.AAPClient, "send") as send, \
                mock.patch.object(m.Controller, "on_packet", on_packet), \
                mock.patch.object(m.Controller, "sync_opentrack"), \
                mock.patch.object(m.os, "unlink"), self.assertLogs("airpods-mouse", "WARNING"):
            m.run(cfg, None, web_port=None, head_only=True)
        self.assertEqual([s[0] for s in seen], [b"bad", b"good"])
        self.assertEqual(seen[0][1:], (True, True, "NullPointer"))
        self.assertNotIn(m.PKT_STEM_EVENTS_ON, [c.args[0] for c in send.call_args_list])

    def test_silent_first_channel_is_reopened(self):
        aap = m.AAPClient("00:00:00:00:00:00")
        aap.pid, aap.place = "200e", "ear"
        self.assertTrue(m.needs_channel_reopen(aap, 100.0, 89.0, -1e9))
        self.assertFalse(m.needs_channel_reopen(aap, 100.0, 95.0, -1e9))       # data was recent
        self.assertFalse(m.needs_channel_reopen(aap, 100.0, 80.0, 75.0))       # just tried
        aap.place = "case"
        self.assertFalse(m.needs_channel_reopen(aap, 100.0, 80.0, -1e9))
        aap.place, aap.rhid_devs = "ear", {"devmotion6": 7}
        self.assertFalse(m.needs_channel_reopen(aap, 100.0, 80.0, -1e9))

    def test_head_only_ignores_mouse_commands(self):
        ctl = m.Controller(m.load_config("/nonexistent.json"), mock.Mock())
        ctl.head_only, ctl.cfg["notifications"], ctl.paused = True, False, False
        for c in ("left_click", "resume", "mode", "scroll"):
            ctl.command(c)
        ctl.ptr.click.assert_not_called()
        self.assertFalse(ctl.scroll_mode)


class Page(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.TemporaryDirectory()
        self.addCleanup(self.d.cleanup)
        path = os.path.join(self.d.name, "config.json")
        with open(path, "w") as f:
            f.write("{}")
        env = mock.patch.dict(os.environ, {"XDG_RUNTIME_DIR": self.d.name, "MOUSEPODS_DATA_DIR": self.d.name})
        env.start()
        self.addCleanup(env.stop)
        self.ui = web.WebUI(m.Controller(m.load_config(path), m.NullPointer(), cfg_path=path), path, 0)
        self.ui.start()
        self.port = self.ui.server.server_address[1]
        self.addCleanup(self.ui.server.server_close)
        self.addCleanup(self.ui.stop)

    def req(self, method, path, body=None, **headers):
        c = http.client.HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            c.request(method, path, body, {k.replace("_", "-"): v for k, v in headers.items()})
            r = c.getresponse()
            return r.status, r.headers, r.read()
        finally:
            c.close()

    def test_no_framing_and_no_cors(self):
        for path in ("/", "/api/ping", "/api/pose"):
            st, h, _ = self.req("GET", path, Origin="https://starman-tech.github.io")
            self.assertEqual((st, h["X-Frame-Options"]), (200, "SAMEORIGIN"))
            self.assertEqual(h["Content-Security-Policy"], "frame-ancestors 'self'")
            self.assertIsNone(h["Access-Control-Allow-Origin"])

    def test_only_own_origin_may_post(self):
        for origin, want in (("https://starman-tech.github.io", 403), ("https://evil.example", 403),
                             ("http://127.0.0.1.evil.example", 403), (f"http://127.0.0.1:{self.port}", 200)):
            st, _, _ = self.req("POST", "/api/cmd", '{"cmd":"recenter"}', Origin=origin, Content_Type="application/json")
            self.assertEqual(st, want, origin)

    def test_panel_summary(self):
        self.ui.dev.battery = [{"part": "left", "level": 80, "state": "battery"},
                               {"part": "case", "level": 255, "state": "unknown"}]
        self.ui.ctl.sample_times.append(time.monotonic())
        st, _, body = self.req("GET", "/api/panel")
        d = json.loads(body)
        self.assertEqual(st, 200)
        self.assertEqual(d["battery"], [{"part": "left", "level": 80}])
        self.assertTrue(d["live"])
        self.assertFalse(d["connected"])
        self.assertEqual(len(d["pose"]), 3)
        self.assertEqual(d["sim"]["curve_yaw"], 1.0)


if __name__ == "__main__":
    unittest.main()
