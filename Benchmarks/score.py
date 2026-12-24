"""Character accuracy = 1 - total Levenshtein distance / reference length."""
import pathlib, unicodedata, sys
def norm(text):
    return ''.join(c for c in unicodedata.normalize('NFKC',text).lower() if c.isalnum())
def distance(a,b):
    row = list(range(len(b)+1))
    for i,x in enumerate(a,1):
        new = [i]
        for j,y in enumerate(b,1):
            new.append(min(new[-1]+1,row[j]+1,row[j-1]+int(x!=y)))
        row = new
    return row[-1]

files = sorted(pathlib.Path('.build/aishell').glob('*.wav'))
assert len(files) == 40
print(len(files), 'clips,', len(set(p.with_suffix('.id').read_text()[:11] for p in files)), 'speakers')
for ext in sys.argv[1:] or ['.mac','.win']:
    errors = total = exact = 0
    for path in files:
        a,b = [norm(path.with_suffix(s).read_text(encoding='utf8')) for s in ['.txt',ext]]
        d = distance(a,b)
        total += len(a)
        errors += d
        exact += int(d == 0)
        if d: print(path.stem, d)
    print(ext, 'errors', errors, 'characters', total, 'accuracy %.2f%%' % (100*(1-errors/total)), 'exact',exact, flush=True)
