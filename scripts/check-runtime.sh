#!/bin/bash
# Usage: check-runtime.sh RUNTIME_DIR [SOURCES.tar]. Never run code from the package.
set -euo pipefail
[[ $# == 1 || $# == 2 ]] || { echo 'Usage: check-runtime.sh RUNTIME_DIR [SOURCES.tar]' >&2; exit 2; }
python3 - "$(dirname "$0")/build-runtime.sh" "$@" <<'PY'
import hashlib, json, subprocess, sys, tarfile
from pathlib import Path

builder, root = map(Path, sys.argv[1:3])

def require(condition, message):
    if not condition:
        sys.exit('Invalid runtime: ' + str(message))

def output(*args):
    return subprocess.check_output(args, text=True).splitlines()

def directory(path, names):
    require(not path.is_symlink() and path.is_dir(), path)
    diff = {p.name for p in path.iterdir()} ^ set(names)
    require(not diff, f'{path}: missing or unexpected entries {sorted(diff)}')

def regular(path):
    require(not path.is_symlink() and path.is_file() and path.stat().st_size > 0
            and path.stat().st_nlink == 1, f'expected nonempty regular file: {path}')

header, libraries, *pins = output('bash', builder, '--contract')
version, arch, target = header.split('|')
libs = libraries.split()
directory(root, ['RUNTIME.json', 'licenses', 'lib'])
manifest = root / 'RUNTIME.json'
regular(manifest)
try:
    data = json.loads(manifest.read_text())
except ValueError as error:
    sys.exit(f'Invalid RUNTIME.json: {error}')
require(isinstance(data, dict), manifest)
for key, value in dict(name='licour-runtime', version=version, architecture=arch,
                       minimumMacOS=target, builtBy='scripts/build-runtime.sh').items():
    require(data.get(key) == value, f'RUNTIME.json: {key}')
listed = data.get('libraries')
require(isinstance(listed, list) and len(listed) == len(libs) and all(n in listed for n in libs), 'libraries')
directory(root / 'lib', libs)
for name in libs:
    regular(root / 'lib' / name)

components = []
sources = {builder.name: hashlib.sha256(builder.read_bytes()).hexdigest()}
licenses = root / 'licenses'
directory(licenses, [pin.split('|')[0] for pin in pins])
for pin in pins:
    name, release, url, sha, license_id, files = pin.split('|')
    components.append(dict(name=name, version=release, url=url, sha256=sha, license=license_id))
    sources[Path(url).name] = sha
    names = [Path(f).name for f in files.split()]
    directory(licenses / name, names)
    for leaf in names:
        regular(licenses / name / leaf)
require(data.get('components') == components, 'component pins')

if len(sys.argv) == 4:
    archive = Path(sys.argv[3])
    regular(archive)
    try:
        with tarfile.open(archive, 'r:') as tar:
            for member in tar:
                require(member.isfile() and member.name in sources, f'unexpected source: {member.name}')
                digest = hashlib.sha256()
                with tar.extractfile(member) as stream:
                    for chunk in iter(lambda: stream.read(1024 * 1024), b''):
                        digest.update(chunk)
                require(digest.hexdigest() == sources.pop(member.name), f'SHA-256: {member.name}')
    except tarfile.TarError as error:
        sys.exit(f'Invalid sources tar: {error}')
    require(not sources, f'missing sources: {sorted(sources)}')

for name in libs:
    lib = root / 'lib' / name
    require(output('lipo', '-archs', lib) == [arch], f'not {arch}-only: {name}')
    subprocess.run(['codesign', '--verify', '--strict', lib], check=True)
    deps = [line.strip().split(' (compatibility version ', 1)[0] for line in output('otool', '-L', lib)[1:]]
    require(deps and deps[0] == '@rpath/' + name, f'install name: {name}')
    for dep in deps[1:]:
        if dep.startswith(('/usr/lib/', '/System/Library/')) and '..' not in Path(dep).parts:
            continue
        require(dep.startswith('@loader_path/') and dep.split('/', 1)[1] in libs,
                f'{name}: unresolved: {dep}')
print('runtime OK')
PY
