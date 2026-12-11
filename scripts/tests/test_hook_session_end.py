"""SessionEnd is queued first and delivered by a detached flusher (contract hook_contract.session_end_delivery).

Agents give a SessionEnd hook only a short budget at exit and then kill it. These tests run the real hook
against local servers and check that it returns at once, that the event is already in the spool when it
returns, that the flusher outlives a kill of the hook's whole process group, that other events keep the
synchronous path, and that concurrent hooks leave a well-formed spool.
"""
import http.server
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import tempfile
import threading
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
HOOK_FILES = ('agent-event-hook.sh', 'transport.sh')
# 계약 hook_contract.session_end_delivery: SessionEnd hook은 네트워크를 기다리지 않는다.
FAST_EXIT_SECONDS = 1.0
# The hook's own curl limit (CURL_MAX_TIME). A held request must be released before it.
CURL_MAX_TIME = 2


class Server:
    """Capture server. With hold, each request waits for release() before it is answered."""

    def __init__(self, hold=False, reject=()):
        self.arrived = []
        self.accepted = []
        self.first_arrival = threading.Event()
        self.released = threading.Event()
        if not hold:
            self.released.set()
        server = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
                event_id = body.get('event_id')
                server.arrived.append(event_id)
                server.first_arrival.set()
                server.released.wait(15)
                status = 400 if event_id in reject else 200
                if status == 200:
                    server.accepted.append(event_id)
                try:
                    self.send_response(status)
                    self.end_headers()
                except OSError:
                    pass

        self.httpd = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.httpd.daemon_threads = True
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()

    @property
    def url(self):
        return f'http://127.0.0.1:{self.httpd.server_port}'

    def release(self):
        self.released.set()

    def close(self):
        self.released.set()
        self.httpd.shutdown()
        self.httpd.server_close()
        self.thread.join()


def refused_url():
    """A local port with nothing listening: connections fail at once."""
    probe = socket.socket()
    probe.bind(('127.0.0.1', 0))
    port = probe.getsockname()[1]
    probe.close()
    return f'http://127.0.0.1:{port}'


class SessionEndDeliveryTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.directory = Path(temporary.name)
        # Run a private copy of the hook so that flusher processes of this test can be found by path.
        self.hooks = self.directory / 'hooks'
        self.hooks.mkdir()
        for name in HOOK_FILES:
            shutil.copy2(ROOT / 'hooks' / name, self.hooks / name)
        self.hook = self.hooks / 'agent-event-hook.sh'
        self.state = self.directory / 'state'
        self.spool = self.state / 'spool.ndjson'
        self.servers = []
        self.addCleanup(temporary.cleanup)
        self.addCleanup(self.stop_flushers)
        self.addCleanup(self.close_servers)

    def close_servers(self):
        for server in self.servers:
            server.close()

    def server(self, **options):
        server = Server(**options)
        self.servers.append(server)
        return server

    def environment(self, url, **extra):
        return {'PATH': extra.pop('PATH', os.environ['PATH']), 'HOME': str(self.directory),
                'MY_DASHBOARD_ENV': str(self.directory / 'missing-env'), 'MY_DASHBOARD_URL': url,
                'MY_DASHBOARD_TOKEN': 'fixture-ingest', 'MY_DASHBOARD_STATE_DIR': str(self.state), **extra}

    @staticmethod
    def stdin(event, session='session-a', **fields):
        return json.dumps({'session_id': session, 'cwd': '/workspace/example', 'hook_event_name': event, **fields})

    def run_hook(self, url, event, event_id, source='claude-code', session='session-a', **extra):
        started = time.monotonic()
        # capture_output waits for both pipes to close: a flusher that kept them open would show up here.
        result = subprocess.run(['bash', str(self.hook), source], input=self.stdin(event, session),
                                env=self.environment(url, MY_DASHBOARD_EVENT_ID=event_id, **extra),
                                cwd=self.directory, text=True, capture_output=True, timeout=30)
        return result, time.monotonic() - started

    def spool_lines(self):
        if not self.spool.exists():
            return []
        return [line for line in self.spool.read_text().splitlines() if line]

    def spooled_ids(self):
        return [json.loads(line)['event_id'] for line in self.spool_lines()]

    def flusher_pids(self):
        marker = str(self.hook).encode()
        found = []
        proc = Path('/proc')
        if proc.is_dir():
            for entry in proc.iterdir():
                if not entry.name.isdigit():
                    continue
                try:
                    argv = (entry / 'cmdline').read_bytes().split(b'\0')
                except OSError:
                    continue
                if b'--flush-spool' in argv and marker in argv:
                    found.append(int(entry.name))
            return found
        rows = subprocess.run(['ps', '-axo', 'pid=,command='], text=True, capture_output=True).stdout
        for row in rows.splitlines():
            if str(self.hook) in row and '--flush-spool' in row:
                found.append(int(row.split()[0]))
        return found

    def wait_flushers(self, timeout=40):
        deadline = time.monotonic() + timeout
        while self.flusher_pids():
            if time.monotonic() > deadline:
                self.fail(f'flusher still running after {timeout}s: {self.flusher_pids()}')
            time.sleep(0.05)

    def wait_for(self, predicate, timeout=20, message='condition'):
        deadline = time.monotonic() + timeout
        while not predicate():
            if time.monotonic() > deadline:
                self.fail(f'timed out waiting for {message}')
            time.sleep(0.02)

    def stop_flushers(self):
        for server in self.servers:
            server.release()
        deadline = time.monotonic() + 40
        while self.flusher_pids() and time.monotonic() < deadline:
            time.sleep(0.05)
        for pid in self.flusher_pids():
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass

    def assert_spool_clean(self):
        leftovers = sorted(path.name for path in self.state.iterdir()
                           if path.name not in ('spool.ndjson', 'heartbeat'))
        self.assertEqual(leftovers, [], 'no lock or temporary spool files remain')

    # ---------- (a) quick return, spooled before return ----------

    def test_SessionEnd은_응답하지_않는_서버에도_바로_끝나고_돌아올_때_이미_스풀에_있다(self):
        server = self.server(hold=True)
        result, elapsed = self.run_hook(server.url, 'SessionEnd', 'end-held')
        spooled_at_return = self.spooled_ids()
        self.assertEqual(result.returncode, 0)
        self.assertEqual((result.stdout, result.stderr), ('', ''))
        self.assertLess(elapsed, FAST_EXIT_SECONDS)
        self.assertEqual(spooled_at_return, ['end-held'])
        # 재전송기가 보낸 요청을 서버가 붙잡고 있다. 놓아 주면 전달되고 스풀이 빈다.
        self.assertTrue(server.first_arrival.wait(10), 'the detached flusher sends the event')
        server.release()
        self.wait_flushers()
        self.assertEqual(server.accepted, ['end-held'])
        self.assertEqual(self.spool_lines(), [])
        self.assert_spool_clean()

    def test_SessionEnd은_닿지_않는_서버면_스풀에_남는다(self):
        result, elapsed = self.run_hook(refused_url(), 'SessionEnd', 'end-refused')
        self.assertEqual(result.returncode, 0)
        self.assertLess(elapsed, FAST_EXIT_SECONDS)
        self.assertEqual(self.spooled_ids(), ['end-refused'])
        self.wait_flushers()
        self.assertEqual(self.spooled_ids(), ['end-refused'])
        self.assert_spool_clean()

    def test_SessionEnd은_source와_상관없이_같은_경로다(self):
        cases = [('claude-code', {}, 'claude-code'), ('claude-code', {'GROK_HOOK_EVENT': 'SessionEnd'}, 'grok'),
                 ('codex', {}, 'codex'), ('devin', {}, 'devin'), ('opencode', {}, 'opencode')]
        server = self.server(hold=True)
        for index, (argument, extra, expected) in enumerate(cases):
            with self.subTest(source=expected):
                event_id = f'end-{expected}'
                result, elapsed = self.run_hook(server.url, 'SessionEnd', event_id, source=argument,
                                                session=f'session-{index}', **extra)
                self.assertEqual(result.returncode, 0)
                self.assertLess(elapsed, FAST_EXIT_SECONDS)
                line = next(json.loads(line) for line in self.spool_lines()
                            if json.loads(line)['event_id'] == event_id)
                self.assertEqual((line['source'], line['event']), (expected, 'SessionEnd'))
        server.release()
        self.wait_flushers()
        self.assertEqual(set(server.accepted), {f'end-{case[2]}' for case in cases})
        self.assertEqual(self.spool_lines(), [])

    # ---------- (b) the flusher survives a kill of the hook's process group ----------

    def kill_agent_group_while_flushing(self, path=None):
        """Run the hook as an agent would and SIGKILL the agent's process group while the flusher sends."""
        server = self.server(hold=True)
        environment = self.environment(server.url, MY_DASHBOARD_EVENT_ID='end-killed',
                                       **({'PATH': path} if path else {}))
        # The agent's hook command: its process group outlives the hook so that the kill reaches
        # everything the hook left in that group.
        agent = subprocess.Popen(['sh', '-c', '"$0" "$1" claude-code; exec sleep 30', shutil.which('bash'),
                                  str(self.hook)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, env=environment, cwd=self.directory,
                                 start_new_session=True)
        agent.stdin.write(self.stdin('SessionEnd').encode())
        agent.stdin.close()
        try:
            self.assertTrue(server.first_arrival.wait(10), 'the flusher sends while the agent group is alive')
            self.assertEqual(self.spooled_ids(), ['end-killed'])
            flushers = self.flusher_pids()
            os.killpg(agent.pid, signal.SIGKILL)
            agent.wait(timeout=10)
        finally:
            if agent.poll() is None:
                agent.kill()
                agent.wait()
            agent.stdout.close()
            agent.stderr.close()
        return server, flushers, agent.pid

    def test_분리된_재전송기는_hook의_프로세스_그룹이_죽어도_전달한다(self):
        server, flushers, agent_group = self.kill_agent_group_while_flushing()
        self.assertTrue(flushers, 'a detached flusher is running')
        for pid in flushers:
            self.assertNotEqual(os.getpgid(pid), agent_group)
            self.assertNotEqual(os.getsid(pid), os.getsid(0), 'the flusher runs in its own session')
        server.release()
        self.wait_flushers()
        self.assertEqual(server.accepted, ['end-killed'])
        self.assertEqual(self.spool_lines(), [])
        self.assert_spool_clean()

    def test_python3가_없으면_perl로_떼어_놓는다(self):
        if not shutil.which('perl'):
            self.skipTest('perl is not installed')
        shadow = self.directory / 'bin-no-python3'
        shadow.mkdir()
        for tool in ('bash', 'sh', 'cat', 'mkdir', 'head', 'iconv', 'wc', 'tr', 'tail', 'mv', 'rm', 'rmdir',
                     'stat', 'date', 'hostname', 'sleep', 'curl', 'sed', 'grep', 'find', 'jq', 'dirname',
                     'perl', 'ps'):
            found = shutil.which(tool)
            if found:
                (shadow / tool).symlink_to(found)
        server, flushers, agent_group = self.kill_agent_group_while_flushing(path=str(shadow))
        self.assertTrue(flushers)
        for pid in flushers:
            self.assertNotEqual(os.getpgid(pid), agent_group)
        server.release()
        self.wait_flushers()
        self.assertEqual(server.accepted, ['end-killed'])
        self.assertEqual(self.spool_lines(), [])

    def test_재작성에_덮여_사라진_SessionEnd_줄은_재전송기가_되살린다(self):
        # 락이 잡혀 있으면 hook은 기다리지 않고 락 없이 줄을 붙인다. 그 줄이 다른 hook의 재작성(tail 뒤
        # mv 전)에 덮인 상황을 만든다: 락을 쥔 채 SessionEnd hook을 돌리고, 재전송기가 락을 기다리는 동안
        # 그 줄을 지운 뒤 락을 놓는다.
        self.state.mkdir()
        lock = self.state / 'spool.lock'
        lock.mkdir()
        server = self.server()
        result, elapsed = self.run_hook(server.url, 'SessionEnd', 'end-overwritten')
        self.assertEqual(result.returncode, 0)
        self.assertLess(elapsed, FAST_EXIT_SECONDS)
        self.assertEqual(self.spooled_ids(), ['end-overwritten'])
        self.assertTrue(self.flusher_pids(), 'the flusher waits for the lock')
        self.spool.write_text('')
        lock.rmdir()
        self.wait_flushers()
        self.assertEqual(server.accepted, ['end-overwritten'])
        self.assertEqual(self.spool_lines(), [])
        self.assert_spool_clean()

    # ---------- reachable server that rejects the head of the spool ----------

    def test_맨_앞_줄이_늘_거절돼도_SessionEnd은_전달된다(self):
        self.state.mkdir()
        self.spool.write_text(json.dumps({'protocol_version': 1, 'source': 'claude-code', 'session_id': 'old',
                                          'project': '/workspace/example', 'event': 'Stop',
                                          'event_id': 'poison'}) + '\n')
        server = self.server(reject=('poison',))
        result, elapsed = self.run_hook(server.url, 'SessionEnd', 'end-behind-poison')
        self.assertEqual(result.returncode, 0)
        self.assertLess(elapsed, FAST_EXIT_SECONDS)
        self.wait_flushers()
        self.assertEqual(server.arrived[0], 'poison', 'the spool is still replayed in order first')
        self.assertIn('end-behind-poison', server.accepted)
        self.assertEqual(self.spooled_ids()[0], 'poison')

    # ---------- (c) other events keep the synchronous path ----------

    def test_SessionEnd이_아닌_이벤트는_예전처럼_hook_안에서_보낸다(self):
        server = self.server()
        for event in ('SessionStart', 'UserPromptSubmit', 'Stop'):
            with self.subTest(event=event):
                result, _ = self.run_hook(server.url, event, f'sync-{event}')
                self.assertEqual(result.returncode, 0)
                # Delivered before the hook returned, without a spool line or a flusher.
                self.assertEqual(server.accepted[-1], f'sync-{event}')
                self.assertEqual(self.flusher_pids(), [])
                self.assertEqual(self.spool_lines(), [])

    def test_SessionEnd이_아닌_이벤트는_응답을_기다린_뒤_실패하면_스풀에_넣는다(self):
        server = self.server(hold=True)
        result, elapsed = self.run_hook(server.url, 'Stop', 'sync-held')
        self.assertEqual(result.returncode, 0)
        self.assertGreaterEqual(elapsed, CURL_MAX_TIME - 0.5, 'the hook waited for its own send')
        self.assertEqual(self.spooled_ids(), ['sync-held'])
        self.assertEqual(self.flusher_pids(), [])

    # ---------- (d) concurrent hooks ----------

    def run_concurrently(self, url, events):
        processes = []
        for index, (event, event_id) in enumerate(events):
            process = subprocess.Popen(['bash', str(self.hook), 'claude-code'], stdin=subprocess.PIPE,
                                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=self.directory,
                                       env=self.environment(url, MY_DASHBOARD_EVENT_ID=event_id))
            processes.append((process, self.stdin(event, session=f'session-{index}').encode()))
        for process, payload in processes:
            process.stdin.write(payload)
            process.stdin.close()
            process.stdin = None
        for process, _ in processes:
            stdout, stderr = process.communicate(timeout=30)
            self.assertEqual((process.returncode, stdout, stderr), (0, b'', b''))

    def test_동시에_끝나는_hook들이_스풀을_깨뜨리지_않는다(self):
        ends = [('SessionEnd', f'end-{n}') for n in range(8)]
        stops = [('Stop', f'stop-{n}') for n in range(4)]
        self.run_concurrently(refused_url(), ends + stops)
        self.wait_flushers()
        ids = self.spooled_ids()  # every line parses as one JSON object
        self.assertEqual(len(ids), len(set(ids)), 'no line is duplicated or merged')
        self.assertTrue(set(event_id for _, event_id in ends) <= set(ids), 'every SessionEnd is kept')
        self.assertTrue(set(ids) <= set(event_id for _, event_id in ends + stops))
        self.assert_spool_clean()
        # 서버가 돌아오면 다음 SessionEnd의 재전송기가 밀린 줄을 순서대로 모두 보낸다.
        server = self.server()
        result, _ = self.run_hook(server.url, 'SessionEnd', 'end-after', session='session-after')
        self.assertEqual(result.returncode, 0)
        self.wait_flushers()
        self.assertEqual(server.accepted[:len(ids)], ids)
        self.assertEqual(set(server.accepted), set(ids) | {'end-after'})
        self.assertEqual(self.spool_lines(), [])
        self.assert_spool_clean()

    def test_동시에_끝나는_SessionEnd은_모두_전달된다(self):
        server = self.server()
        ends = [('SessionEnd', f'end-{n}') for n in range(8)]
        self.run_concurrently(server.url, ends)
        self.wait_flushers()
        # 다른 재전송기가 먼저 보낸 줄을 되살려 다시 보낼 수 있다 - event_id 멱등이 흡수한다.
        self.assertEqual(set(server.accepted), set(event_id for _, event_id in ends))
        self.assertEqual(self.spool_lines(), [])
        self.assert_spool_clean()


if __name__ == '__main__':
    unittest.main()
