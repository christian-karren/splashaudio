#!/usr/bin/env bash
set -euo pipefail

cache=$1
mkdir -p "$cache"

fetch() {
    local source=$1 target=$2
    [[ ! -s "$target" ]] || return 0
    mkdir -p "$(dirname "$target")"
    curl --fail --location --silent --show-error --retry 3 --output "$target.partial" "$source"
    mv "$target.partial" "$target"
}

fetch_component() {
    local source=$1 target=$2 component=$3 file
    for file in analytics/coremldata.bin coremldata.bin metadata.json model.mil weights/weight.bin; do
        fetch "$source/$component/$file" "$target/$component/$file"
    done
}

# Only ship the compiled components that FluidAudio 0.18.8 loads.
asr="https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml/resolve/ee09c569f73759e6d44c9bd16766f477b2b36d39"
vad="https://huggingface.co/FluidInference/silero-vad-coreml/resolve/b419383c55c110e2c9271fa6ee0ea83d03c70d96"
for component in Encoder Preprocessor Decoder JointDecision; do
    fetch_component "$asr" "$cache/parakeet-tdt-0.6b-v2" "$component.mlmodelc"
done
fetch "$asr/parakeet_vocab.json" "$cache/parakeet-tdt-0.6b-v2/parakeet_vocab.json"
fetch_component "$vad" "$cache" "silero-vad-unified-256ms-v6.2.1.mlmodelc"
