import concurrent.futures
import json
import pathlib
import shutil
import sys
import urllib.request

COREML_REPO = "argmaxinc/whisperkit-coreml"
COREML_REVISION = "0f63a7800b00dd0226abd051b906c246e1907482"
TOKENIZER_REPO = "openai/whisper-tiny.en"
TOKENIZER_REVISION = "87c7102498dcde7456f24cfd30239ca606ed9063"
MODEL = "openai_whisper-tiny.en"
TOKENIZER_FILES = {"tokenizer.json", "tokenizer_config.json", "config.json"}
HOST = "https://huggingface.co"


def tree(repo, revision, path=""):
    with urllib.request.urlopen(f"{HOST}/api/models/{repo}/tree/{revision}{path}?recursive=true", timeout=60) as response:
        return json.load(response)


def fetch(repo, revision, entry, target):
    if target.is_file() and target.stat().st_size == entry["size"]:
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    partial = target.with_suffix(target.suffix + ".part")
    url = f"{HOST}/{repo}/resolve/{revision}/{entry['path']}"
    with urllib.request.urlopen(url, timeout=90) as response, partial.open("wb") as output:
        shutil.copyfileobj(response, output)
    if partial.stat().st_size != entry["size"]:
        raise RuntimeError(f"Incomplete download: {entry['path']}")
    partial.replace(target)


def main():
    destination = pathlib.Path(sys.argv[1])
    models = [entry for entry in tree(COREML_REPO, COREML_REVISION, f"/{MODEL}")
              if entry["type"] == "file" and ".mlmodelc/" in entry["path"]]
    tokenizer = [entry for entry in tree(TOKENIZER_REPO, TOKENIZER_REVISION)
                 if entry["type"] == "file" and entry["path"] in TOKENIZER_FILES]
    if not models or {entry["path"] for entry in tokenizer} != TOKENIZER_FILES:
        raise RuntimeError("Starter model manifest is incomplete")
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
        jobs = [pool.submit(fetch, COREML_REPO, COREML_REVISION, entry,
                            destination / entry["path"].removeprefix(f"{MODEL}/"))
                for entry in models]
        jobs += [pool.submit(fetch, TOKENIZER_REPO, TOKENIZER_REVISION, entry,
                             destination / entry["path"]) for entry in tokenizer]
        for job in jobs:
            job.result()
    license_file = destination.parent / "Apache-2.0.txt"
    if not license_file.exists():
        with urllib.request.urlopen("https://www.apache.org/licenses/LICENSE-2.0.txt", timeout=30) as response:
            license_file.write_bytes(response.read())


if __name__ == "__main__":
    main()
