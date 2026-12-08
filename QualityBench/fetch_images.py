"""위키미디어 커먼즈에서 CC0 사진을 받아 품질 테스트 세트를 만든다.

- CC0 범주("CC-Zero")에 있는 사진만 검색하고, 파일별 라이선스(LicenseShortName)를 다시 확인한다.
- 받은 사진은 images/ 에 저장하고(git 제외), 출처·라이선스는 manifest.json 에 남긴다.

사용법: python3 fetch_images.py            # 후보를 받아 candidates/ 에 저장
        python3 fetch_images.py --pick     # manifest.json 에 적힌 것만 images/ 로 받기
"""
import json
import pathlib
import sys
import time
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).parent
USER_AGENT = {"User-Agent": "FileKitQualityBench/0.1 (local quality evaluation)"}

# 메뉴바·단축키로 빠르게 배경을 지우는 상황에서 흔한 피사체
TERMS = {
    # 미술관 소장품(초상화·판화)이 많이 걸려서, 예전에 CC0로 공개된 Unsplash 사진으로 찾는다
    "person": ["woman Unsplash", "man Unsplash", "portrait Unsplash", "hair Unsplash"],
    "animal": ["cat sitting", "dog Unsplash"],
    "product": ["sneaker shoe", "handbag", "glass bottle", "wristwatch", "headphones"],
    "object": ["potted plant", "chair", "bicycle", "car side view"],
    "food": ["food plate", "fruit bowl"],
}


def fetch(url: str) -> bytes:
    """요청이 너무 잦다고(429) 하면 기다렸다가 다시 시도한다"""
    for attempt in range(5):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=USER_AGENT), timeout=60) as response:
                return response.read()
        except urllib.error.HTTPError as error:
            if error.code != 429:
                raise
            print(f"  잠시 대기 ({30 * (attempt + 1)}초)", flush=True)
            time.sleep(30 * (attempt + 1))
    raise RuntimeError(f"받지 못함: {url}")


def api(params: dict) -> dict:
    params = {**params, "format": "json", "formatversion": "2"}
    return json.loads(fetch("https://commons.wikimedia.org/w/api.php?" + urllib.parse.urlencode(params)))


def search(term: str, limit: int) -> list[dict]:
    data = api({
        "action": "query", "generator": "search", "gsrnamespace": 6, "gsrlimit": limit,
        "gsrsearch": f'{term} filetype:bitmap incategory:"CC-Zero"',
        # 썸네일은 위키미디어 표준 크기만 쓴다 (https://w.wiki/GHai)
        "prop": "imageinfo", "iiprop": "url|size|extmetadata", "iiurlwidth": 1920,
    })
    results = []
    for page in data.get("query", {}).get("pages", []):
        info = page["imageinfo"][0]
        license_name = info.get("extmetadata", {}).get("LicenseShortName", {}).get("value", "")
        # 범주에 있어도 파일 정보의 라이선스가 CC0 가 아니면 쓰지 않는다
        if license_name != "CC0" or min(info["width"], info["height"]) < 1000:
            continue
        results.append({
            "title": page["title"],
            "license": license_name,
            "page": info["descriptionurl"],
            "download": info["thumburl"],
        })
    return results


def download(url: str, path: pathlib.Path) -> None:
    """이미 받은 파일은 건너뛴다"""
    if path.exists():
        return
    path.write_bytes(fetch(url))
    time.sleep(3)


def safe_name(category: str, index: int, title: str) -> str:
    stem = "".join(c if c.isalnum() else "_" for c in title.removeprefix("File:").rsplit(".", 1)[0])[:40]
    return f"{category}_{index:02d}_{stem}.jpg"


def fetch_candidates() -> None:
    folder = ROOT / "candidates"
    folder.mkdir(exist_ok=True)
    found = []
    for category, terms in TERMS.items():
        for term in terms:
            for item in search(term, limit=8)[:3]:
                name = safe_name(category, len(found), item["title"])
                download(item["download"], folder / name)
                found.append({"file": name, "category": category, **item})
                print(f"  {name}", flush=True)
            time.sleep(1)
            # 중간에 멈춰도 받은 목록이 남도록 매번 저장한다
            (folder / "candidates.json").write_text(json.dumps(found, ensure_ascii=False, indent=2))
    (folder / "candidates.json").write_text(json.dumps(found, ensure_ascii=False, indent=2))
    print(f"후보 {len(found)}장 → {folder}")


def fetch_picked() -> None:
    folder = ROOT / "images"
    folder.mkdir(exist_ok=True)
    for item in json.loads((ROOT / "manifest.json").read_text()):
        download(item["download"], folder / item["file"])
    print(f"테스트 이미지 준비 완료 → {folder}")


if __name__ == "__main__":
    fetch_picked() if "--pick" in sys.argv else fetch_candidates()
