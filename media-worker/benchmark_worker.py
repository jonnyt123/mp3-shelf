"""Synthetic local audio-processing benchmark, not a network or iPhone test."""
import argparse
import json
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from media_worker import Recording, process


def benchmark(count=8, duration=30):
    if not 2 <= count <= 32 or not 3 <= duration <= 120:
        raise ValueError("benchmark bounds exceeded")
    results = []
    with tempfile.TemporaryDirectory(prefix="shelf-benchmark-") as directory:
        root = Path(directory)
        source = root / "fixture.m4a"
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i",
                        f"sine=frequency=440:duration={duration}", "-c:a", "aac", str(source)], check=True)
        for workers in (1, 2):
            output = root / str(workers)
            output.mkdir()
            def convert(i):
                return process(source, output / f"{i}.mp3",
                               Recording(f"Fixture {i}", "Synthetic", "Benchmark", duration), "mp3")
            start = time.perf_counter()
            with ThreadPoolExecutor(max_workers=workers) as pool:
                files = list(pool.map(convert, range(count)))
            elapsed = time.perf_counter() - start
            results.append({"workers": workers, "files": len(files), "elapsed_seconds": round(elapsed, 3),
                            "files_per_second": round(count / elapsed, 3)})
    return {"fixture_duration_seconds": duration, "results": results,
            "scope": "local AAC-to-MP3 processing, tagging and full decode; no HTTP or native playback"}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--count", type=int, default=8)
    parser.add_argument("--duration", type=int, default=30)
    args = parser.parse_args()
    print(json.dumps(benchmark(args.count, args.duration), indent=2))
