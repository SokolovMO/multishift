"""Exercise the actual remote publication program against a disposable local origin."""
import hashlib
import json
from pathlib import Path
import sys

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'scripts'))
from publish_release import REMOTE_PROGRAM, publication_bases


def sha(data):
    return hashlib.sha256(data).hexdigest()


def origin(root, refresh=False):
    old = root / 'releases' / 'old'
    old.mkdir(parents=True)
    (root / 'current').symlink_to(old)
    (old / 'appcast.xml').write_bytes(b'old feed')
    (old / 'MultiShift-old.zip').write_bytes(b'original')
    previous = {'build': 17 if refresh else 16, 'sha256': sha(b'original')}
    (old / 'latest.json').write_text(json.dumps(previous))
    (old / 'SHA256SUMS').write_text('')
    incoming = root / 'incoming'
    incoming.mkdir()
    name = 'MultiShift-16-17-arm64.delta'
    (incoming / name).write_bytes(b'delta')
    delta = dict(from_build=16, to_build=17, archive=name, sha256=sha(b'delta'), bytes=5,
                 base_archive_sha256=sha(b'original'))
    client = dict(from_build=16, to_build=17, archive=name, patch_sha256=delta['sha256'],
                  selected_delta=True, installed=False, binary_delta_applied_and_validated=True,
                  downloaded_bytes=5, expected_bytes=5)
    new = dict(build=17, sha256=previous['sha256'] if refresh else sha(b'new'),
               deltas=[delta], client_checks=[client])
    (incoming / 'latest.json').write_text(json.dumps(new))
    (incoming / 'SHA256SUMS').write_text(delta['sha256'] + '  ' + name + '\n')
    (incoming / 'appcast.xml').write_bytes(b'new feed')
    args = dict(BASE=root, EXPECTED_CURRENT=str(old), EXPECTED_MANIFEST=previous, REFRESH_DELTAS=refresh,
                INCOMING=incoming, IDENTITY='new', HASHES={p.name: sha(p.read_bytes()) for p in incoming.iterdir()})
    return args, old, incoming, name, new


def phase(args, stage):
    try:
        exec(REMOTE_PROGRAM, dict(args, STAGE=stage))
    except SystemExit as exc:
        if exc.code != 0:
            raise


@pytest.mark.parametrize('refresh', [False, True])
def test_stage_is_repeatable_and_keeps_feed_private_until_commit(tmp_path, refresh):
    args, old, incoming, name, _ = origin(tmp_path, refresh)
    current = tmp_path / 'current'
    for _ in range(2):
        phase(args, True)
        assert current.resolve() == old
        assert (current / 'appcast.xml').read_bytes() == b'old feed'
        assert (current / name).samefile(incoming / name)
        assert not (tmp_path / 'previous').exists()
    phase(args, False)
    assert (current / 'appcast.xml').read_bytes() == b'new feed'
    assert (current / 'MultiShift-old.zip').read_bytes() == b'original'
    assert (tmp_path / 'previous').resolve() == old


@pytest.mark.parametrize('issue', ['collision', 'dangling', 'changed-feed', 'changed-current',
                                    'changed-manifest', 'unstaged', 'removed', 'extra-file'])
def test_fails_closed(tmp_path, issue):
    args, old, incoming, name, _ = origin(tmp_path)
    current = tmp_path / 'current'
    if issue == 'collision':
        (old / name).write_bytes(b'different')
    elif issue == 'dangling':
        (old / name).symlink_to(old / 'missing')
    elif issue != 'unstaged':
        phase(args, True)
        if issue == 'changed-feed':
            (incoming / 'appcast.xml').write_bytes(b'tampered')
        elif issue == 'changed-current':
            current.unlink()
            current.symlink_to(old.parent / 'other')
        elif issue == 'changed-manifest':
            (old / 'latest.json').write_text('{}')
        elif issue == 'removed':
            (old / name).unlink()
        elif issue == 'extra-file':
            (incoming / 'private').write_bytes(b'extra')
    before = current.resolve()
    with pytest.raises(SystemExit):
        phase(args, issue in ('collision', 'dangling'))
    assert current.resolve() == before
    assert (old / 'appcast.xml').read_bytes() == b'old feed'
    if issue == 'collision':
        assert (old / name).read_bytes() == b'different'


def test_requires_exact_previous_bases(tmp_path):
    args, old, _, _, new = origin(tmp_path)
    before = args['EXPECTED_MANIFEST']
    assert publication_bases(new, before, [old], False) == {16: old}
    for invalid in ([], [old, old]):
        with pytest.raises(ValueError):
            publication_bases(new, before, invalid, False)
    with pytest.raises(ValueError, match='published ZIP'):
        publication_bases(new, dict(before, sha256=sha(b'other')), [old], False)
    with pytest.raises(ValueError, match='increase'):
        publication_bases(new, new, [old], False)


@pytest.mark.parametrize('bad_probe', [False, 'raise', 'local-url', 'other-feed', 'wrong-size'])
def test_cli_gates_flip_on_actual_client_proof(tmp_path, monkeypatch, bad_probe):
    import check_delta_client
    import publish_release as publish
    from types import SimpleNamespace
    args, old, release, name, new = origin(tmp_path)
    events = []
    monkeypatch.setattr(publish, 'verify', lambda *_: new)
    monkeypatch.setattr(sys, 'argv', ['publish_release.py', str(release), '--previous-release', str(old),
                                    '--report-dir', str(tmp_path / 'reports'), '--skip-beget-mirror'])

    def remote(cmd, **kwargs):
        if kwargs.get('capture_output'):
            return SimpleNamespace(stdout=json.dumps(dict(path=str(old), manifest=args['EXPECTED_MANIFEST'])))
        if 'input' in kwargs:
            events.append('stage' if 'STAGE = True' in kwargs['input'] else 'flip')

    def probe(base, directory, seed, sparkle, report, *, staged):
        events.append('probe')
        assert staged and base == old and directory == release
        assert report == tmp_path / 'reports/public-16-17.json'
        if bad_probe == 'raise':
            raise ValueError('HTTP failure')
        proof = dict(new['client_checks'][0], staged_public_delta_url=publish.URL + name,
                     candidate_feed_sha256=args['HASHES']['appcast.xml'])
        if bad_probe == 'local-url':
            proof['staged_public_delta_url'] = 'http://127.0.0.1/' + name
        elif bad_probe == 'other-feed':
            proof['candidate_feed_sha256'] = sha(b'other')
        elif bad_probe == 'wrong-size':
            proof['downloaded_bytes'] += 1
        return proof

    monkeypatch.setattr(publish.subprocess, 'run', remote)
    monkeypatch.setattr(check_delta_client, 'check', probe)
    if bad_probe:
        with pytest.raises(ValueError):
            publish.main()
        assert events == ['stage', 'probe']
    else:
        publish.main()
        assert events == ['stage', 'probe', 'flip']
