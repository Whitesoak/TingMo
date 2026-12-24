"""Generate continuous speech from AISHELL clips, or score predicted breaks."""
from array import array
from pathlib import Path
import wave
import sys

root = Path('.build/joins')
inputs = sorted(Path('.build/aishell').glob('*.wav'))

def trim(file):
    with wave.open(str(file), 'rb') as reader:
        assert (reader.getnchannels(), reader.getframerate(), reader.getsampwidth()) == (1,16000,2)
        data = array('h', reader.readframes(reader.getnframes()))
    active = [i for i, s in enumerate(data) if abs(s) >= 250]
    return data[max(0,active[0]-640):active[-1]+641].tobytes()

def prepare():
    assert len(inputs) == 40, 'Run python3 Benchmarks/samples.py first'
    root.mkdir(exist_ok=True)
    for gap in (0, 180, 600):
        for i in range(0,len(inputs),5):
            clips = inputs[i:i+5]
            dest = root / f'{gap:03}-{i:02}.wav'
            with wave.open(str(dest), 'wb') as output:
                output.setparams((1,2,16000,0,'NONE','NONE'))
                output.writeframes((b'\0\0'*(gap*16)).join(map(trim, clips)))
            dest.with_suffix('.txt').write_text('\n'.join(
                f.with_suffix('.txt').read_text(encoding='utf8').strip() for f in clips),encoding='utf8')

def lines(path):
    chunks = [''.join(c for c in s.lower() if c.isalnum())
              for s in path.read_text(encoding='utf8').splitlines()]
    text = ''
    cuts = []
    for chunk in filter(None,chunks):
        if text:
            cuts.append(len(text))
        text += chunk
    return text,cuts

def align(a, b):
    # Map offsets in the reference onto the recognized text by edit distance.
    rows = [list(range(len(b)+1))]
    for i,x in enumerate(a,1):
        line = [i]
        for j,y in enumerate(b,1):
            line.append(min(line[-1]+1,rows[-1][j]+1,rows[-1][j-1]+int(x!=y)))
        rows.append(line)
    i,j = len(a),len(b)
    positions = {}
    while i:
        positions[i] = j
        if j and rows[i][j] == rows[i-1][j-1] + int(a[i-1]!=b[j-1]):
            i,j = i-1,j-1
        elif rows[i][j] == rows[i-1][j]+1:
            i -= 1
        else:
            j -= 1
    return positions

def score(ext):
    for gap in (0,180,600):
        hits = expected = predicted = 0
        files = sorted(root.glob(f'{gap:03}-*.wav'))
        assert len(files) == 8
        for file in files:
            ref, cuts = lines(file.with_suffix('.txt'))
            actual, breaks = lines(file.with_suffix(ext))
            positions = align(ref,actual)
            expected += len(cuts)
            predicted += len(breaks)
            for i in cuts:
                match = min(breaks,key=lambda k:abs(k-positions[i]),default=None)
                if match is not None and abs(match-positions[i]) <= 1:
                    hits += 1
                    breaks.remove(match)
        print(f'{ext} {gap}ms  matched {hits}/{expected}  extra {predicted-hits}  F1 {2*hits/(expected+predicted):.1%}')

if __name__ == '__main__':
    if len(sys.argv)==1:
        prepare()
    for ext in sys.argv[1:]:
        score(ext)
