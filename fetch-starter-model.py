import concurrent.futures
import pathlib
import shutil
import sys
import urllib.request

COREML_REPO = "argmaxinc/whisperkit-coreml"
COREML_REVISION = "0f63a7800b00dd0226abd051b906c246e1907482"
TOKENIZER_REPO = "openai/whisper-tiny.en"
TOKENIZER_REVISION = "87c7102498dcde7456f24cfd30239ca606ed9063"
MODEL = "openai_whisper-tiny.en"
MODEL_FILES = (
    ("AudioEncoder.mlmodelc/analytics/coremldata.bin", 243),
    ("AudioEncoder.mlmodelc/coremldata.bin", 347),
    ("AudioEncoder.mlmodelc/metadata.json", 1807),
    ("AudioEncoder.mlmodelc/model.mil", 308780),
    ("AudioEncoder.mlmodelc/model.mlmodel", 54965),
    ("AudioEncoder.mlmodelc/weights/weight.bin", 16422784),
    ("MelSpectrogram.mlmodelc/analytics/coremldata.bin", 243),
    ("MelSpectrogram.mlmodelc/coremldata.bin", 328),
    ("MelSpectrogram.mlmodelc/metadata.json", 1848),
    ("MelSpectrogram.mlmodelc/model.mil", 10132),
    ("MelSpectrogram.mlmodelc/weights/weight.bin", 354080),
    ("TextDecoder.mlmodelc/analytics/coremldata.bin", 243),
    ("TextDecoder.mlmodelc/coremldata.bin", 633),
    ("TextDecoder.mlmodelc/metadata.json", 4754),
    ("TextDecoder.mlmodelc/model.mil", 135272),
    ("TextDecoder.mlmodelc/model.mlmodel", 108558),
    ("TextDecoder.mlmodelc/weights/weight.bin", 59215664),
)
TOKENIZER_FILES = (
    ("config.json", 1937),
    ("tokenizer.json", 2405679),
    ("tokenizer_config.json", 805),
)
HOST = "https://huggingface.co"


def fetch(url, target, size):
    if target.is_file() and target.stat().st_size == size:
        return
    target.parent.mkdir(parents=True, exist_ok=True)
    partial = target.with_suffix(target.suffix + ".part")
    with urllib.request.urlopen(url, timeout=90) as response, partial.open("wb") as output:
        shutil.copyfileobj(response, output)
    if partial.stat().st_size != size:
        raise RuntimeError(f"Incomplete download: {target.name}")
    partial.replace(target)


def main():
    destination = pathlib.Path(sys.argv[1])
    model_url = f"{HOST}/{COREML_REPO}/resolve/{COREML_REVISION}/{MODEL}"
    tokenizer_url = f"{HOST}/{TOKENIZER_REPO}/resolve/{TOKENIZER_REVISION}"
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
        jobs = [pool.submit(fetch, f"{base}/{path}", destination / path, size)
                for base, files in ((model_url, MODEL_FILES), (tokenizer_url, TOKENIZER_FILES))
                for path, size in files]
        for job in jobs:
            job.result()
    license_file = destination.parent / "Apache-2.0.txt"
    if not license_file.exists():
        with urllib.request.urlopen("https://www.apache.org/licenses/LICENSE-2.0.txt", timeout=30) as response:
            license_file.write_bytes(response.read())


if __name__ == "__main__":
    main()
