from pathlib import Path

from focus_blocker.hosts import BLOCK_END, BLOCK_START, HostsManager


def make(tmp_path: Path, body: str = "127.0.0.1 localhost\n") -> Path:
    p = tmp_path / "hosts"
    p.write_text(body, encoding="utf-8")
    return p


def test_block_and_unblock_roundtrip(tmp_path):
    path = make(tmp_path)
    mgr = HostsManager(["example.com", "www.example.com"], path=path)

    assert not mgr.is_blocked()
    mgr.block()
    assert mgr.is_blocked()

    content = path.read_text()
    assert BLOCK_START in content and BLOCK_END in content
    assert "127.0.0.1\texample.com" in content
    assert "::1\twww.example.com" in content
    assert "127.0.0.1 localhost" in content  # original content preserved

    mgr.unblock()
    assert not mgr.is_blocked()
    assert BLOCK_START not in path.read_text()
    assert "127.0.0.1 localhost" in path.read_text()


def test_block_is_idempotent(tmp_path):
    path = make(tmp_path)
    mgr = HostsManager(["example.com"], path=path)
    mgr.block()
    mgr.block()
    content = path.read_text()
    assert content.count(BLOCK_START) == 1
    assert content.count("127.0.0.1\texample.com") == 1


def test_dedupes_blocklist(tmp_path):
    path = make(tmp_path)
    mgr = HostsManager(["a.com", "a.com", "b.com"], path=path)
    mgr.block()
    assert path.read_text().count("127.0.0.1\ta.com") == 1


def test_unblock_when_absent_is_safe(tmp_path):
    path = make(tmp_path)
    mgr = HostsManager(["a.com"], path=path)
    mgr.unblock()  # should not raise
    assert "127.0.0.1 localhost" in path.read_text()
