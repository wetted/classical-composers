#!/usr/bin/env python3
"""Download composer portraits from Wikipedia (public domain) into images/."""
import json
import time
import urllib.request

COMPOSERS = {
    "bach": "Johann Sebastian Bach",
    "mozart": "Wolfgang Amadeus Mozart",
    "beethoven": "Ludwig van Beethoven",
    "chopin": "Frédéric Chopin",
    "tchaikovsky": "Pyotr Ilyich Tchaikovsky",
    "vivaldi": "Antonio Vivaldi",
    "brahms": "Johannes Brahms",
    "liszt": "Franz Liszt",
    "haydn": "Joseph Haydn",
    "rachmaninoff": "Sergei Rachmaninoff",
}

API = "https://en.wikipedia.org/api/rest_v1/page/summary/{}?redirect=true"
UA = {"User-Agent": "ClassicalComposersSite/1.0 (educational project)"}


def main():
    results = {}
    for key, title in COMPOSERS.items():
        url = API.format(urllib.parse.quote(title))
        req = urllib.request.Request(url, headers=UA)
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = json.load(resp)
        img = data.get("originalimage", {}).get("source") or data.get("thumbnail", {}).get("source")
        if not img:
            results[key] = f"NO IMAGE ({title})"
            continue
        ext = img.rsplit(".", 1)[-1].lower()
        if ext not in ("jpg", "jpeg", "png"):
            ext = "jpg"
        path = f"images/{key}.{ext}"
        for attempt in range(5):
            try:
                time.sleep(2 + attempt * 3)
                req2 = urllib.request.Request(img, headers=UA)
                with urllib.request.urlopen(req2, timeout=60) as resp2, open(path, "wb") as out:
                    out.write(resp2.read())
                results[key] = f"{path} <- {img}"
                break
            except urllib.error.HTTPError as e:
                if attempt == 4:
                    results[key] = f"FAILED: HTTP {e.code} ({img})"
    for k, v in results.items():
        print(f"{k}: {v}")


if __name__ == "__main__":
    main()