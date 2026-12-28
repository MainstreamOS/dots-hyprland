#!/usr/bin/env python3
"""A LocalSend sender that goes away frees the receiver, and only its own session.

Runs the real receive.py on a local port with a short patience, off the network.
"""
import http.client
import json
import os
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[2] / 'dots/.config/quickshell/ii/scripts/localsend'
QUIET = 2.0
RUN = '''
import sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[1])
import receive
server = receive.ThreadingHTTPServer
receive.PORT = int(sys.argv[3])
receive.ThreadingHTTPServer = lambda address, handler: server(("127.0.0.1", address[1]), handler)
receive.multicast_presence = lambda stop: None
receive.QUIET_SECONDS = receive.Handler.timeout = float(sys.argv[4])
sys.argv = ["receive.py", sys.argv[2]]
sys.exit(receive.main() or 0)
'''


class Receiver:
    def __init__(self, tmp):
        self.folder = Path(tmp) / 'got'
        self.folder.mkdir()
        with socket.socket() as s:
            s.bind(('127.0.0.1', 0))
            self.port = s.getsockname()[1]
        env = {**os.environ, 'HOME': tmp, 'XDG_STATE_HOME': tmp + '/state', 'XDG_CONFIG_HOME': tmp + '/config',
               'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/nonexistent'}
        self.log = Path(tmp) / 'out'
        self.process = subprocess.Popen([sys.executable, '-c', RUN, str(SCRIPTS), str(self.folder), str(self.port), str(QUIET)],
                                        env=env, stdout=self.log.open('w'), stderr=subprocess.DEVNULL)
        self.wait('READY:')

    def lines(self):
        return [line for line in self.log.read_text().splitlines() if not line.startswith('PROGRESS:')]

    def wait(self, start, seconds=15):
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            if any(line.startswith(start) for line in self.lines()):
                return True
            time.sleep(0.05)
        raise AssertionError(f'no {start} in {self.lines()}')

    def post(self, path, body=b''):
        c = http.client.HTTPConnection('127.0.0.1', self.port, timeout=10)
        c.request('POST', '/api/localsend/v2/' + path, body)
        r = c.getresponse()
        return r.status, r.read()

    def offer(self, alias, **files):
        status, body = self.post('prepare-upload', json.dumps(
            {'info': {'alias': alias}, 'files': {n: {'fileName': n, 'size': s} for n, s in files.items()}}).encode())
        return status, json.loads(body) if status == 200 else None

    def target(self, session, name):
        return f'upload?sessionId={session["sessionId"]}&fileId={name}&token={session["files"][name]}'

    def stall(self, session, name, size, sent):
        """Starts a file and stops partway, with the connection left open."""
        s = socket.create_connection(('127.0.0.1', self.port))
        s.sendall(f'POST /api/localsend/v2/{self.target(session, name)} HTTP/1.1\r\nHost: x\r\nContent-Length: {size}\r\n\r\n'.encode()
                  + b'x' * sent)
        return s


class ReceiveTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.r = Receiver(self.tmp.name)

    def tearDown(self):
        self.r.process.kill()
        self.r.process.wait()
        self.tmp.cleanup()

    def test_whole_transfer(self):
        _, a = self.r.offer('Phone', one=3, two=4)
        self.assertEqual(self.r.post(self.r.target(a, 'one'), b'abc')[0], 200)
        self.assertEqual(self.r.offer('Other', x=1)[0], 409, 'one sender at a time')
        self.assertEqual(self.r.post(self.r.target(a, 'two'), b'abcd')[0], 200)
        self.assertEqual(self.r.lines()[1:], ['SESSION:Phone', 'SESSION_DONE:2'])
        self.assertEqual(sorted(p.name for p in self.r.folder.iterdir()), ['one', 'two'])
        self.assertEqual(self.r.offer('Other', x=1)[0], 200)

    def test_gone_between_two_files(self):
        _, a = self.r.offer('Phone', one=3, two=4)
        self.r.post(self.r.target(a, 'one'), b'abc')
        self.r.wait('CANCELLED')
        status, b = self.r.offer('Other', x=1)
        self.assertEqual(status, 200)
        self.assertEqual(self.r.post(self.r.target(a, 'two'), b'abcd')[0], 403)
        self.assertEqual(self.r.post(self.r.target(b, 'x'), b'x')[0], 200)
        self.assertEqual(self.r.lines()[1:], ['SESSION:Phone', 'CANCELLED', 'SESSION:Other', 'SESSION_DONE:1'])

    def test_gone_during_a_file(self):
        _, a = self.r.offer('Phone', one=1000)
        with self.r.stall(a, 'one', 1000, 10):
            self.r.wait('ERROR:upload of one failed')
        self.assertEqual(list(self.r.folder.iterdir()), [])
        self.assertEqual(self.r.offer('Other', x=1)[0], 200)

    def test_a_slow_sender_is_not_gone(self):
        _, a = self.r.offer('Phone', one=4)
        with self.r.stall(a, 'one', 4, 0) as s:
            for _ in range(4):  # longer in all than the receiver's patience
                time.sleep(QUIET * 0.4)
                s.sendall(b'x')
            self.r.wait('SESSION_DONE:1')
        self.assertEqual(self.r.lines()[1:], ['SESSION:Phone', 'SESSION_DONE:1'])

    def test_an_old_upload_leaves_the_next_sender_alone(self):
        _, a = self.r.offer('Phone', one=1000)
        with self.r.stall(a, 'one', 1000, 10):
            self.assertEqual(self.r.post(f'cancel?sessionId={a["sessionId"]}')[0], 200)
            _, b = self.r.offer('Other', x=4)
            with self.r.stall(b, 'x', 4, 1) as s:
                for _ in range(3):  # past the end of the old upload's patience
                    time.sleep(QUIET * 0.5)
                    s.sendall(b'x')
                self.r.wait('SESSION_DONE:1')
        self.assertEqual(self.r.lines()[1:], ['SESSION:Phone', 'CANCELLED', 'SESSION:Other', 'SESSION_DONE:1'])
        self.assertEqual([p.name for p in self.r.folder.iterdir()], ['x'])

    def test_turned_off_during_a_file(self):
        _, a = self.r.offer('Phone', one=1000)
        with self.r.stall(a, 'one', 1000, 10):
            end = time.monotonic() + 5
            while not list(self.r.folder.iterdir()) and time.monotonic() < end:
                time.sleep(0.05)
            self.assertEqual([p.name for p in self.r.folder.iterdir()], ['one.part'])
            self.r.process.send_signal(signal.SIGTERM)
            self.assertEqual(self.r.process.wait(5), 0)
        self.assertEqual(list(self.r.folder.iterdir()), [])


if __name__ == '__main__':
    unittest.main()
