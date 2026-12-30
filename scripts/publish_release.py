"""Publish a verified static MultiShift release to Beget. No proxy restart."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import uuid
import xml.etree.ElementTree as ET
from build_release import ROOT, NS, key_material, sign
from release_deltas import validate_deltas, require_client_check, validate_refresh

REMOTE = 'beget_spb'
BEGET_MIRROR = 'beget_spb'
BEGET_DOWNLOADS = '/srv/beget-web/downloads/multishift'
BASE = '/var/www/multishift'
URL = 'https://sokolovmo.ru/multishift/'


def sync_beget_mirror(directory, manifest):
    """Sync immutable release artifacts to Beget RU download mirror before flipping appcast."""
    names = [manifest['archive']]
    if manifest.get('installer'):
        names.append(manifest['installer'])
    for d in manifest.get('deltas', []):
        if d.get('archive') and d['archive'] not in names:
            names.append(d['archive'])
    checksums = {name: hashlib.sha256((directory / name).read_bytes()).hexdigest() for name in names}
    stage = f'{BEGET_DOWNLOADS}/.stage-{uuid.uuid4().hex}'
    subprocess.run(['ssh', BEGET_MIRROR, 'mkdir', '-p', stage], check=True)
    try:
        subprocess.run(['rsync', '-t', *(str(directory / n) for n in names), f'{BEGET_MIRROR}:{stage}/'], check=True)
        mirror_prog = r'''
import hashlib, os
from pathlib import Path
dst = Path(DST)
stage = Path(STAGE)
for name, expected in CHECKSUMS.items():
    src = stage / name
    if hashlib.sha256(src.read_bytes()).hexdigest() != expected:
        raise SystemExit('Beget mirror checksum mismatch: ' + name)
    src.chmod(0o644)
    dest = dst / name
    try:
        os.link(src, dest)
    except FileExistsError:
        if dest.is_symlink() or not dest.is_file() or hashlib.sha256(dest.read_bytes()).hexdigest() != expected:
            raise SystemExit('Immutable mirror file collision: ' + name)
    src.unlink()
stage.rmdir()
print('Synced to Beget mirror:', len(CHECKSUMS), 'files')
'''
        mirror_prog = f'DST={BEGET_DOWNLOADS!r}\nSTAGE={stage!r}\nCHECKSUMS={checksums!r}\n' + mirror_prog
        subprocess.run(['ssh', BEGET_MIRROR, 'python3', '-'], input=mirror_prog, text=True, check=True)
    except Exception:
        subprocess.run(['ssh', BEGET_MIRROR, 'rm', '-rf', stage], check=False)
        raise


def verify(directory, seed, sparkle):
    manifest = json.loads((directory / 'latest.json').read_text())
    public, key = key_material(seed.read_bytes())
    if manifest['updater_public_key'] != public:
        raise ValueError('wrong signing key')
    archive = directory / manifest['archive']
    if archive.name != manifest['archive'] or not archive.name.endswith('-arm64.zip'):
        raise ValueError('invalid archive name')
    if archive.stat().st_size != manifest['bytes'] or hashlib.sha256(archive.read_bytes()).hexdigest() != manifest['sha256']:
        raise ValueError('archive changed after signing')
    sign(sparkle / 'bin/sign_update', key, directory / 'appcast.xml', verify=True)
    item = ET.parse(directory / 'appcast.xml').find('./channel/item')
    enclosure = item.find('enclosure')
    if enclosure.get('url') != URL + archive.name or item.find(f'{{{NS}}}version').text != str(manifest['build']):
        raise ValueError('feed does not describe this release or server')
    sign(sparkle / 'bin/sign_update', key, archive, verify=True, signature=enclosure.get(f'{{{NS}}}edSignature'))
    for name in ['index.html', 'install.sh', 'LICENSE', 'THIRD-PARTY-NOTICES.md', 'SHA256SUMS', manifest['source']]:
        if Path(name).name != name or not (directory / name).is_file():
            raise ValueError('required distribution file missing')
    allowed = {'index.html', 'install.sh', 'LICENSE', 'THIRD-PARTY-NOTICES.md',
               'SHA256SUMS', 'latest.json', 'appcast.xml', manifest['source'], manifest['archive']}
    if installer := manifest.get('installer'):
        if Path(installer).name != installer or not installer.endswith('-arm64.dmg'):
            raise ValueError('invalid installer name')
        dmg = directory / installer
        if dmg.stat().st_size != manifest['installer_bytes'] or hashlib.sha256(dmg.read_bytes()).hexdigest() != manifest['installer_sha256']:
            raise ValueError('installer changed after signing')
        sign(sparkle / 'bin/sign_update', key, dmg, verify=True, signature=manifest['installer_signature'])
        allowed.add(installer)
    allowed |= validate_deltas(directory, manifest, item, URL,
                               lambda path, signature: sign(sparkle / 'bin/sign_update', key, path, verify=True, signature=signature))
    # Optional public media must exactly match the reviewed repository assets.
    for name in ('multishift-demo.mp4', 'multishift-demo-poster.png'):
        media = directory / name
        if media.exists():
            expected = ROOT / 'release-site' / name
            if not expected.is_file() or hashlib.sha256(media.read_bytes()).digest() != hashlib.sha256(expected.read_bytes()).digest():
                raise ValueError('public media differs from reviewed asset: ' + name)
            allowed.add(name)
    if any(p.name not in allowed or p.is_symlink() or not p.is_file() for p in directory.iterdir()):
        raise ValueError('unexpected distribution file; refuse to upload extra files')
    checked_names = set()
    for line in (directory / 'SHA256SUMS').read_text().splitlines():
        digest, name = line.split('  ', 1)
        if name in checked_names: raise ValueError('Duplicate checksum entry')
        checked_names.add(name)
        if Path(name).name != name or hashlib.sha256((directory / name).read_bytes()).hexdigest() != digest:
            raise ValueError('checksum mismatch')
    required = {manifest['archive'], manifest['source']} | {d['archive'] for d in manifest.get('deltas', [])}
    if manifest.get('installer'): required.add(manifest['installer'])
    if not required <= checked_names: raise ValueError('Missing required checksums')
    return manifest


def publication_bases(manifest, previous, folders, refresh):
    """Bind the required checks to exact base archives before any upload."""
    if refresh:
        validate_refresh(previous, manifest)
    elif manifest['build'] <= previous['build']:
        raise ValueError('Build number must increase')
    deltas = {d['from_build']: d for d in manifest['deltas']}
    required = set(deltas)
    if refresh:
        required.difference_update(d['from_build'] for d in previous.get('deltas', []))
    else:
        require_client_check(manifest, previous['build'])
        if deltas[previous['build']]['base_archive_sha256'] != previous['sha256']:
            raise ValueError('Delta does not start from the published ZIP')
    for build in deltas:
        require_client_check(manifest, build)
    bases = {}
    for folder in folders:
        base = json.loads((folder / 'latest.json').read_text())
        build = base['build']
        if build in bases or build not in deltas or base['sha256'] != deltas[build]['base_archive_sha256']:
            raise ValueError('Duplicate or mismatched --previous-release: ' + str(folder))
        bases[build] = folder.resolve()
    if not bases or required - bases.keys():
        raise ValueError('Missing --previous-release for builds: ' + str(sorted(required - bases.keys())))
    return bases


def main():
    from check_delta_client import check
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('--previous-release', type=Path, action='append', required=True,
                        help='Exact source release for each new delta (repeatable)')
    parser.add_argument('--report-dir', type=Path, help='External directory for pre-publication client checks')
    parser.add_argument('--refresh-deltas', action='store_true', help='Publish only added delta metadata for the SAME immutable release')
    parser.add_argument('--skip-beget-mirror', action='store_true', help='Skip syncing immutable download artifacts to Beget mirror')
    parser.add_argument('--seed', type=Path, default=Path.home() / 'Library/Application Support/MultiReleases/Signing/MultiShift.seed')
    parser.add_argument('--sparkle', type=Path, default=Path('/tmp/multishift-sparkle-2.10.0'))
    args = parser.parse_args()
    directory = args.directory.resolve()
    reports = (args.report_dir or directory.with_name(directory.name + '-prepublish')).resolve()
    if reports.is_relative_to(directory):
        raise ValueError('Reports must be outside the release directory')
    manifest = verify(directory, args.seed, args.sparkle)
    hashes = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in directory.iterdir()}
    snapshot_program = "import json;from pathlib import Path;p=Path('/var/www/multishift/current');print(json.dumps({'path':str(p.resolve()),'manifest':json.loads((p/'latest.json').read_text())}))"
    snapshot = json.loads(subprocess.run(['ssh', REMOTE, 'python3', '-'], input=snapshot_program, text=True, capture_output=True, check=True).stdout)
    previous = snapshot['manifest']
    bases = publication_bases(manifest, previous, args.previous_release, args.refresh_deltas)
    identity = f"build-{int(manifest['build'])}-{manifest['sha256'][:16]}"
    if args.refresh_deltas:
        identity += '-deltas-' + hashlib.sha256((directory / 'appcast.xml').read_bytes()).hexdigest()[:12]
    incoming = BASE + '/incoming-' + uuid.uuid4().hex
    subprocess.run(['ssh', REMOTE, 'mkdir', '-p', incoming], check=True)
    subprocess.run(['rsync', '-rtc', '--link-dest=' + snapshot['path'], str(directory) + '/', REMOTE + ':' + incoming + '/'], check=True)
    def run_phase(stage):
        params = dict(BASE=BASE, EXPECTED_CURRENT=snapshot['path'], EXPECTED_MANIFEST=previous,
                      REFRESH_DELTAS=args.refresh_deltas, INCOMING=incoming, IDENTITY=identity,
                      HASHES=hashes, STAGE=stage)
        program = ''.join(f'{name} = {value!r}\n' for name, value in params.items()) + REMOTE_PROGRAM
        subprocess.run(['ssh', REMOTE, 'python3', '-'], input=program, text=True, check=True)

    run_phase(stage=True)
    checks = []
    for build, base in bases.items():
        report = reports / f"public-{build}-{manifest['build']}.json"
        if report.is_symlink():
            raise ValueError('Unsafe report link')
        result = check(base, directory, args.seed, args.sparkle, report, staged=True)
        if (result.get('candidate_feed_sha256') != hashes['appcast.xml']
                or result.get('staged_public_delta_url') != URL + result['archive']):
            raise ValueError('Client did not check this candidate feed and public URL')
        checks.append(result)
        require_client_check(dict(manifest, client_checks=checks), build)
        print('Verified public delta:', result['staged_public_delta_url'], result['downloaded_bytes'], report)
    if not args.skip_beget_mirror:
        sync_beget_mirror(directory, manifest)
    run_phase(stage=False)
    print(URL)


# Both invocations validate the snapshot and every uploaded byte under the same lock.
REMOTE_PROGRAM = r'''
import fcntl, hashlib, json, os
from pathlib import Path
root = Path(BASE)
with (root / '.publish.lock').open('w') as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    incoming = Path(INCOMING)
    if incoming.is_symlink() or {p.name for p in incoming.iterdir()} != HASHES.keys():
        raise SystemExit('Unexpected incoming files')
    def matches(path, expected):
        return not path.is_symlink() and path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest() == expected
    for name, digest in HASHES.items():
        if not matches(incoming / name, digest):
            raise SystemExit('Remote checksum mismatch: ' + name)
    manifest = json.loads((incoming / 'latest.json').read_text())
    incoming.chmod(0o755)
    for entry in incoming.iterdir():
        if entry.stat().st_mode & 0o777 != 0o644:
            if entry.stat().st_nlink > 1:
                raise SystemExit('Unexpected permissions on a shared file')
            entry.chmod(0o644)
    releases = root / 'releases'
    releases.mkdir(exist_ok=True)
    target = releases / IDENTITY
    if target.exists() or target.is_symlink():
        raise SystemExit('Release already exists; do not overwrite immutable builds')
    current = root / 'current'
    old = current.resolve() if current.is_symlink() else None
    if not old or old.parent != releases or str(old) != EXPECTED_CURRENT:
        raise SystemExit('Current release changed during upload; retry against the new base')
    if old:
        previous = json.loads((old / 'latest.json').read_text())
        if previous != EXPECTED_MANIFEST:
            raise SystemExit('Current manifest changed during upload')
        if REFRESH_DELTAS:
            ignored = {'deltas', 'client_checks'}
            if {k:v for k,v in previous.items() if k not in ignored} != {k:v for k,v in manifest.items() if k not in ignored}:
                raise SystemExit('Delta refresh cannot replace immutable artifacts')
            old_checksums = dict(line.split('  ',1)[::-1] for line in (old / 'SHA256SUMS').read_text().splitlines())
            new_checksums = dict(line.split('  ',1)[::-1] for line in (incoming / 'SHA256SUMS').read_text().splitlines())
            if any(new_checksums.get(name) != digest for name,digest in old_checksums.items()):
                raise SystemExit('Delta refresh changed an immutable checksum')
        elif int(previous['build']) >= int(manifest['build']):
            raise SystemExit('Build number must increase')
        if not REFRESH_DELTAS and not any(d.get('from_build') == previous['build'] for d in manifest.get('deltas', [])):
            raise SystemExit('Missing delta from previous published build')
        # Caddy serves these files from current. Never replace a previously visible URL.
        for name, digest in HASHES.items():
            if name.startswith('MultiShift-') and os.path.lexists(old / name) and not matches(old / name, digest):
                raise SystemExit('Immutable artifact collision: ' + name)
        for delta in manifest['deltas']:
            name = delta['archive']
            if STAGE and not os.path.lexists(old / name):
                os.link(incoming / name, old / name)
            if not matches(old / name, delta['sha256']):
                raise SystemExit('Public delta missing or changed: ' + name)
        if STAGE:
            print('Staged public delta URLs. Current feed unchanged.')
            raise SystemExit(0)
        # Old ZIP/source links remain available after the directory switch.
        for pattern in ('MultiShift-*.zip', 'MultiShift-*.dmg', 'MultiShift-*-source.tar.gz', 'MultiShift-*.delta'):
            for archive in old.glob(pattern):
                destination = incoming / archive.name
                if not destination.exists():
                    os.link(archive, destination)
    if manifest.get('installer') and not (incoming / 'installer.dmg').exists():
        os.link(incoming / manifest['installer'], incoming / 'installer.dmg')
    incoming.rename(target)
    if old:
        temporary = root / '.previous-next'
        temporary.unlink(missing_ok=True)
        temporary.symlink_to(old)
        temporary.replace(root / 'previous')
    temporary = root / '.current-next'
    temporary.unlink(missing_ok=True)
    temporary.symlink_to(target)
    temporary.replace(current)
    print('Published', target.name)
'''


if __name__ == '__main__':
    main()
