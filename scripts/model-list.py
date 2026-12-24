#!/usr/bin/env python3
"""Writes Resources/models.json: which model files the app downloads, from where, and their checksums.
Takes the newest revision of each source, but only if its files are the ones in the tested local copy."""
import hashlib, json, os, sys, urllib.request
M = os.environ.get("MODELS", os.path.expanduser("~/Code/dictation-build/models"))
PARTS = [("nano", "FluidInference/cohere-transcribe-2.0-nano-coreml", M + "/nano/q8", ""),
         ("voices", "FluidInference/speaker-diarization-coreml", M + "/voices/speaker-diarization", "speaker-diarization/"),
         ("full", "handy-computer/cohere-transcribe-2.0-gguf", M + "/cohere-transcribe-2.0-Q4_K_M.gguf", "")]
def digest(p, kind="sha256", head=b""):
    h = hashlib.new(kind, head)
    with open(p, "rb") as f:
        while b := f.read(1 << 22): h.update(b)
    return h.hexdigest()
out = []
for name, repo, local, prefix in PARTS:
    d = json.load(urllib.request.urlopen(f"https://huggingface.co/api/models/{repo}?blobs=true"))
    remote = {s["rfilename"]: s for s in d["siblings"]}; files = []; texts = {}
    paths = [local] if os.path.isfile(local) else sorted(os.path.join(r, f) for r, _, fs in os.walk(local, followlinks=True) for f in fs if f != ".DS_Store")
    for p in paths:
        rel = os.path.basename(p) if p == local else os.path.relpath(p, local)
        size, sha = os.path.getsize(p), digest(p); git = digest(p, "sha1", b"blob %d\0" % size)
        if rel == ".fluidaudio-revision": texts[prefix + rel] = open(p).read(); continue
        same = [r for r, s in remote.items() if (s.get("lfs") or {}).get("sha256") == sha or s["blobId"] == git]
        same.sort(key=lambda r: (not r.endswith(rel), len(r)))
        if not same:
            if size < 100: texts[prefix + rel] = open(p).read(); continue
            sys.exit(f"{repo}: {rel} is not in the newest revision; test the new model first")
        files.append({"from": same[0], "to": prefix + rel, "size": size, "sha256": sha})
    out.append({"name": name, "repo": repo, "revision": d["sha"], "files": files, "texts": texts})
    print(name, d["sha"][:10], len(files), "files", sum(f["size"] for f in files) // 1_000_000, "MB", "texts:", list(texts), files[0]["from"])
json.dump({"parts": out}, open(os.path.join(os.path.dirname(__file__), "../Resources/models.json"), "w"), indent=1)
