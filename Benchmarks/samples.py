"""Download evenly spaced AISHELL-1 test examples for local evaluation."""
import concurrent.futures, json, pathlib, subprocess, time, wave

root = pathlib.Path('.build/aishell')
root.mkdir(parents=True, exist_ok=True)

def fetch(url):
    return subprocess.check_output(['curl', '-fsSL', '--retry', '2', '--max-time', '45', url])

def sample(index):
    for attempt in range(3):
        try:
            path = root / f'{index:04d}.wav'
            if not path.exists():
                url = 'https://datasets-server.huggingface.co/rows?dataset=TwinkStart%%2FAISHELL-1&config=default&split=test&offset=%d&length=1' % index
                row = json.loads(fetch(url))['rows'][0]['row']
                clip = fetch(next(a['src'] for a in row['audio'] if a['type'] == 'audio/wav'))
                path.with_suffix('.txt').write_text(row['text'].replace(' ', ''), encoding='utf8')
                path.with_suffix('.id').write_text(row['name'], encoding='utf8')
                path.write_bytes(clip)
            with wave.open(str(path)) as audio:
                assert audio.getframerate() == 16000 and audio.getnchannels() == 1 and audio.getsampwidth() == 2
                return audio.getnframes() / 16000
        except Exception as exc:
            path.unlink(missing_ok=True)
            print(index, type(exc).__name__, flush=True)
            time.sleep(2)
    raise ValueError(index)

with concurrent.futures.ThreadPoolExecutor(4) as pool:
    durations = list(pool.map(sample, range(0, 7160, 179)))
print(len(durations), 'clips', round(sum(durations),2), 's')
