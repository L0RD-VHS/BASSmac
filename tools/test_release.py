import hashlib
import pathlib
import shutil
import tempfile
import zipfile

from release import ROOT, prepare, repo_from_remote, version

assert repo_from_remote('https://github.com/user/BASSmac.git') == 'user/BASSmac'
assert repo_from_remote('git@github.com:user/BASSmac.git') == 'user/BASSmac'
assert repo_from_remote('ssh://git@github.com/user/BASSmac') == 'user/BASSmac'
try:
    repo_from_remote('https://example.com/user/BASSmac')
except ValueError:
    pass
else:
    raise AssertionError('Refuse a non-GitHub origin')
with tempfile.TemporaryDirectory() as tmp:
    root = pathlib.Path(tmp) / 'BASSmac'
    shutil.copytree(ROOT, root, ignore=shutil.ignore_patterns('dist','.build','.git','__pycache__'))
    v = version(root)
    (root / 'Resources/local.ttf').write_bytes(b'local font')
    (root / 'Vendor/Addons/private.dylib').write_bytes(b'local SDK')
    result = prepare(root)
    digest = hashlib.sha256(result.read_bytes()).digest()
    assert hashlib.sha256(prepare(root).read_bytes()).digest() == digest
    with zipfile.ZipFile(result) as z:
        names = z.namelist()
        assert z.testzip() is None
        assert 'BASSmac/Sources/main.swift' in names and 'BASSmac/release.sh' in names
        assert not any(n.endswith(('.ttf','.dylib','.zip')) or '/downloads/' in n for n in names)
        assert f'v{v}' in z.read('BASSmac/docs/index.html').decode()
    assert (root / 'docs/downloads' / result.name).read_bytes() == result.read_bytes()
    assert list((root / 'docs/downloads').glob('BASSmac-*-source.zip')) == [root / 'docs/downloads' / result.name]
    assert (root/'docs/config.js').read_bytes() == (ROOT/'docs/config.js').read_bytes()
print('PASS: release preparation, reproducibility, website version/downloads, archive exclusions, origin validation')
