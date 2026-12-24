"""Cross-publish an offline Windows x64 folder. Run from the repository root."""
import hashlib, pathlib, shutil, subprocess, tarfile, sys

root = pathlib.Path(__file__).resolve().parents[1]
out = root / 'dist' / 'TingMo-Windows-x64'
temp = root / '.build'
temp.mkdir(exist_ok=True)
base = 'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/'

def check(file, digest):
    h = hashlib.sha256()
    with file.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1 << 20), b''):
            h.update(chunk)
    if h.hexdigest() != digest:
        raise ValueError('Unexpected SHA-256 for ' + file.name)

def download(name, target, sha, url=base):
    if not target.exists():
        working = target.with_suffix('.part')
        subprocess.run(['curl', '-fsSL', '--retry', '3', url+name, '-o', str(working)], check=True)
        check(working, sha)
        working.replace(target)
    check(target, sha)

package = 'sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17'
archive = temp / 'mandarin.tar.bz2'
download(package+'.tar.bz2', archive, '7d1efa2138a65b0b488df37f8b89e3d91a60676e416f515b952358d83dfd347e')
vad = temp / 'silero_vad.onnx'
download(vad.name, vad, '9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6')
punct = 'sherpa-onnx-punct-ct-transformer-zh-en-vocab272727-2024-04-12-int8'
punct_archive = temp / 'punctuation.tar.bz2'
download(punct + '.tar.bz2', punct_archive,
         'c0d5aa5f8eeb686032345e180bedf39319dc2e0556781c6264bcadba8328a6e1',
         'https://github.com/k2-fsa/sherpa-onnx/releases/download/punctuation-models/')
subprocess.run(['dotnet','publish',str(root / 'Windows/Desktop'), '-c','Release','-o',str(out),
                '-p:DebugType=None','-p:DebugSymbols=false'], check=True)
models = out / 'models'
models.mkdir(exist_ok=True)
shutil.copyfile(vad, models / vad.name)
with tarfile.open(archive,'r:bz2') as contents:
    for name in ['model.int8.onnx', 'tokens.txt']:
        with contents.extractfile(package+'/'+name) as source, (models/name).open('wb') as target:
            shutil.copyfileobj(source, target)
with tarfile.open(punct_archive,'r:bz2') as contents:
    with contents.extractfile(punct+'/model.int8.onnx') as source, (models/'punct.int8.onnx').open('wb') as target:
        shutil.copyfileobj(source, target)
shutil.copytree(root / 'Windows/Licenses', out / 'Licenses', dirs_exist_ok=True)
shutil.copyfile(root/'Windows/使用说明.txt', out/'使用说明.txt')
if '--no-zip' not in sys.argv:
    print(shutil.make_archive(str(out), 'zip', out.parent, out.name))
