"""Run from the repository root with Python 3.12+ and standard Godot 4.7.2."""
import hashlib
import os
import platform
import re
import subprocess
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path

from build_desktop import APP, DEST, ROOT, VERSION, check_mac, readme, require

SYSTEM = platform.system()
REPORT = ROOT / 'build' / 'reports'
REPORT.mkdir(parents=True, exist_ok=True)
TOOLS = Path(os.environ.get('RUNNER_TEMP', ROOT / 'build')) / 'godot-ci'
TOOLS.mkdir(parents=True, exist_ok=True)
RELEASE = '4.7.2-stable'
HASHES = {
    'export_templates.tpz': 'ca4d71c4d7b81dfc15d1a98baa07534aa95b03fdda78a0075b06672e1648d2e5f40980c9adc28d23e1b92e732ee7bf3461997aa804af74ec2fcd7a93ccb84079',
    'linux.x86_64.zip': '9aa00f7a605200940bce3027a567b782f49bd8e940dd06ae9e987bd65aee1b1467edd56ed84fcdcbdd44354bf613bdbb4e5d2913e925850368e150c59ed54c65',
    'macos.universal.zip': '38aa16e5bba2083941fc5b3e54be0089bd4cc35e32415f5b9fd9a8a6a7b9818255d44532ea8ef94b5aef56c4b407c2d634fa4f657e4ebe681ebbf59b7bac69ca',
    'win64.exe.zip': '83decd58fdf67b9d657958a1ae6bf1929c20785315a81effe245874cdc57acb709bf868e00778a96984338c1b29dafdb453c6847747694621c6ecf5da2259993',
}


def fetch(suffix):
    name = 'Godot_v' + RELEASE + '_' + suffix
    path = TOOLS / name
    url = 'https://github.com/godotengine/godot-builds/releases/download/' + RELEASE + '/' + name
    subprocess.run(['curl.exe' if SYSTEM == 'Windows' else 'curl', '-fLsS',
                    '--retry', '3', '-o', str(path), url], check=True)
    with path.open('rb') as stream:
        require(hashlib.file_digest(stream, 'sha512').hexdigest() == HASHES[suffix], name)
    return path


def install():
    suffix = {'Linux':'linux.x86_64', 'Windows':'win64.exe', 'Darwin':'macos.universal'}[SYSTEM]
    archive = fetch(suffix+'.zip')
    if SYSTEM == 'Darwin':
        subprocess.run(['ditto','-x','-k',archive,TOOLS], check=True)
        editor = TOOLS / 'Godot.app/Contents/MacOS/Godot'
    else:
        with zipfile.ZipFile(archive) as z:
            z.extractall(TOOLS)
        editor = next(TOOLS.glob('*console.exe' if SYSTEM == 'Windows' else '*.x86_64'))
        editor.chmod(0o755)
    require(editor.is_file(), 'Missing Godot editor')
    if SYSTEM != 'Darwin':
        base = Path(os.environ['APPDATA'])/'Godot' if SYSTEM=='Windows' else Path.home()/'.local/share/godot'
        target = base/'export_templates/4.7.2.stable'
        target.mkdir(parents=True, exist_ok=True)
        names = ['windows_release_x86_64.exe'] if SYSTEM=='Windows' else ['macos.zip','linux_release.x86_64']
        with zipfile.ZipFile(fetch('export_templates.tpz')) as z:
            for name in names+['version.txt']:
                (target/name).write_bytes(z.read('templates/'+name))
    with open(os.environ['GITHUB_ENV'],'a',encoding='utf8') as env:
        print('GODOT='+str(editor),file=env)


def run(label, args, **env):
    log = REPORT / (label+'.log')
    print(label, flush=True)
    with log.open('wb') as out:
        result = subprocess.run(args, cwd=ROOT, stdout=out, stderr=subprocess.STDOUT,
                                env={**os.environ, **env}, timeout=150)
    text = log.read_text(encoding='utf8',errors='replace')
    if result.returncode or re.search(r'(?m)^\s*(SCRIPT ERROR|ERROR):',text):
        print(text[-1800:])
        raise RuntimeError(label)


def isolated(folder):
    return dict(APPDATA=str(folder), XDG_DATA_HOME=str(folder), HOME=str(folder),
                XDG_CONFIG_HOME=str(folder), XDG_CACHE_HOME=str(folder))


def test(editor):
    run('import',[editor,'--headless','--path',ROOT,'--import'])
    tests = sorted((ROOT/'tests').glob('*_smoke_test.gd'))
    require(tests, 'Missing tests')
    failed = []
    for path in tests:
        with tempfile.TemporaryDirectory() as tmp:
            try:
                run(path.stem,[editor,'--headless','--path',ROOT,'-s','res://tests/'+path.name],**isolated(tmp))
            except (RuntimeError,subprocess.TimeoutExpired):
                failed.append(path.name)
    print(len(tests),'suites;',len(failed),'failed')
    require(not failed,str(failed))


def windows(editor):
    DEST.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        exe = Path(tmp)/(APP+'.exe')
        run('windows-export',[editor,'--headless','--path',ROOT,'--export-release','Windows Desktop',exe])
        with zipfile.ZipFile(DEST/f'{APP}-{VERSION}-Windows-x86_64.zip','w',zipfile.ZIP_DEFLATED) as z:
            for path in [exe,ROOT/'LICENSE.txt',ROOT/'THIRD_PARTY_NOTICES.txt']:
                z.write(path,path.name)
            z.writestr('README.txt',readme('Windows'))


def unpack(tmp):
    if SYSTEM == 'Darwin':
        archive = DEST/f'{APP}-{VERSION}-macOS-universal-adhoc.zip'
        with zipfile.ZipFile(archive) as z:
            check_mac(z)
        subprocess.run(['ditto','-x','-k',archive,tmp],check=True)
        bundle = tmp/(APP+'.app')
        exe = bundle/'Contents/MacOS'/APP
        run('codesign',['codesign','--verify','--deep','--strict','--verbose=2',bundle])
        run('architectures',['lipo',exe,'-verify_arch','arm64','x86_64'])
        return exe
    if SYSTEM == 'Windows':
        with zipfile.ZipFile(DEST/f'{APP}-{VERSION}-Windows-x86_64.zip') as z:
            z.extractall(tmp)
        return tmp/(APP+'.exe')
    with tarfile.open(DEST/f'{APP}-{VERSION}-Linux-x86_64.tar.gz') as tar:
        tar.extractall(tmp,filter='data')
    return tmp/APP/APP


def native(editor):
    with tempfile.TemporaryDirectory() as folder:
        tmp = Path(folder)
        exe = unpack(tmp)
        library = tmp/'library'
        env = isolated(tmp)
        run('seed',[editor,'--headless','--path',ROOT,'-s','res://tools/make_demo.gd','--',library],**env)
        require(any(p.is_file() for p in library.rglob('*')), 'Empty sample library')
        flag = '--ink-root=' if APP=='InkWell' else '--log-root='
        args = ['--',flag+library.as_posix(),'--tapedeck-root='+(tmp/'music').as_posix()]
        for screen in ['shelf','book']:
            run('native-'+screen,[exe,'--headless','--quit-after','30','--log-file',
                str(REPORT/(screen+'.txt')),*args,'--screen='+screen],**env)
            log = (REPORT/(screen+'.txt')).read_text(encoding='utf8',errors='replace')
            require('Godot Engine' in log and 'ERROR:' not in log, 'Native startup failed: '+screen)
        for screen in ['shelf','book']:
            png = REPORT/(screen+'.png')
            try:
                position = ['--position','-4000,-4000'] if SYSTEM=='Windows' and not os.getenv('GITHUB_ACTIONS') else []
                run('render-'+screen,[exe,*position,'--audio-driver','Dummy','--rendering-method','gl_compatibility','--quit-after','600',
                    *args,'--screen='+screen,'--ui-scale=1','--size=1280x800','--shot='+png.as_posix()],**env)
                require(png.read_bytes().startswith(b'\x89PNG') and png.stat().st_size>1024,'Missing screenshot')
            except (ValueError,RuntimeError,OSError,subprocess.TimeoutExpired):
                if SYSTEM=='Linux':
                    raise
                print('::warning::Screenshot unavailable on this runner. Inspect render logs.')


if __name__=='__main__':
    task = sys.argv[1]
    if task=='install':
        install()
    else:
        {'test':test,'windows':windows,'native':native}[task](os.environ['GODOT'])
