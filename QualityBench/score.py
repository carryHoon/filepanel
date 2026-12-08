"""배경 제거 결과를 기준(Canva 결과 또는 합성 정답)과 비교해 점수와 비교 이미지를 만든다.

사용법: python3 score.py <결과 폴더> <기준 폴더> [--sheet]
  예) python3 score.py results/filekit-d6619b0/removeBackground results/canva --sheet

점수 (파일 이름이 같은 것끼리 비교, 기준 해상도에 맞춰서):
  IoU        피사체 영역(알파 0.5 이상)이 얼마나 겹치는지. 1이 완벽. 피사체를 잘못 잡으면 낮아진다.
  edge_err   기준 경계 주변(±경계폭)의 평균 알파 오차. 0이 완벽. 가장자리 품질.
  width      반투명 가장자리의 평균 두께(px). 기준과 비슷할수록 좋다. 크면 흐릿하다.
  halo       반투명 가장자리 픽셀 중 원래 배경색이 비치는 비율(%). 흰 테두리 같은 것. 낮을수록 좋다.
"""
import pathlib
import sys

import numpy as np
from PIL import Image


def box_sum(mask: np.ndarray, radius: int) -> np.ndarray:
    padded = np.pad(mask.astype(np.float64), ((radius + 1, radius), (radius + 1, radius)), mode="edge")
    c = padded.cumsum(0).cumsum(1)
    d = 2 * radius + 1
    return c[d:, d:] - c[:-d, d:] - c[d:, :-d] + c[:-d, :-d]


def load(path: pathlib.Path, size=None) -> np.ndarray:
    image = Image.open(path).convert("RGBA")
    if size and image.size != size:
        image = image.resize(size, Image.LANCZOS)
    return np.asarray(image).astype(np.float32) / 255


def scores(pred: np.ndarray, ref: np.ndarray, source: np.ndarray | None) -> dict:
    a, r = pred[..., 3], ref[..., 3]
    radius = max(3, round(max(r.shape) / 256))  # 3840px 기준 ±15px
    fg_ref, fg_pred = r >= 0.5, a >= 0.5
    union = (fg_ref | fg_pred).sum()
    iou = (fg_ref & fg_pred).sum() / union if union else 1.0
    band = (box_sum(fg_ref, radius) > 0) & (box_sum(~fg_ref, radius) > 0)
    edge_err = float(np.abs(a - r)[band].mean()) if band.any() else 0.0
    boundary = (box_sum(fg_pred, 1) > 0) & (box_sum(~fg_pred, 1) > 0)
    semi = (a > 0.05) & (a < 0.95)
    width = (semi & band).sum() / max(boundary.sum() / 2, 1)
    halo = float("nan")  # 원본이 없으면 계산하지 않는다
    if source is not None and semi.any():
        # 반투명 픽셀 색이 바로 바깥 배경색과 거의 같으면 배경이 비치는 것으로 본다
        outside = (r < 0.02).astype(np.float32)
        weight = box_sum(outside, radius * 2)
        bg = np.stack([box_sum(source[..., c] * outside, radius * 2) for c in range(3)], -1) / np.maximum(weight, 1)[..., None]
        near_bg = np.linalg.norm(pred[..., :3] - bg, axis=-1) < 0.08
        halo = float((near_bg & semi & (weight > 0)).sum() / semi.sum() * 100)
    return {"IoU": float(iou), "edge_err": edge_err, "width": float(width), "halo": halo}


def sheet(name: str, source: np.ndarray | None, pred: np.ndarray, ref: np.ndarray, folder: pathlib.Path) -> None:
    """원본 | 기준 | 파일킷 (어두운 배경 위)"""
    dark = np.array([0.1, 0.1, 0.12])
    over = lambda x: x[..., :3] * x[..., 3:4] + dark * (1 - x[..., 3:4])
    tiles = ([source[..., :3]] if source is not None else []) + [over(ref), over(pred)]
    row = np.concatenate(tiles, 1)
    image = Image.fromarray((row * 255).astype(np.uint8))
    image.thumbnail((2400, 2400))
    image.save(folder / f"{name}.jpg", quality=88)


def main() -> None:
    pred_dir, ref_dir = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
    # 원본 폴더 (halo 계산과 비교 이미지에 쓴다). --images=폴더 로 바꿀 수 있다.
    images_dir = next((pathlib.Path(a.split("=", 1)[1]) for a in sys.argv if a.startswith("--images=")),
                      pathlib.Path(__file__).parent / "images")
    sheet_dir = pred_dir / "sheets"
    if "--sheet" in sys.argv:
        sheet_dir.mkdir(exist_ok=True)

    rows = []
    for ref_path in sorted(ref_dir.glob("*.png")):
        pred_path = pred_dir / ref_path.name
        if not pred_path.exists():
            rows.append((ref_path.stem, None))
            continue
        ref = load(ref_path)
        size = (ref.shape[1], ref.shape[0])
        pred = load(pred_path, size)
        source_path = next(iter(images_dir.glob(ref_path.stem + ".*")), None)
        source = load(source_path, size) if source_path else None
        rows.append((ref_path.stem, scores(pred, ref, source)))
        if "--sheet" in sys.argv:
            sheet(ref_path.stem, source, pred, ref, sheet_dir)

    print(f"{'이미지':40s} {'IoU':>6s} {'edge_err':>9s} {'width':>6s} {'halo%':>6s}")
    valid = [s for _, s in rows if s]
    for name, s in rows:
        if s is None:
            print(f"{name[:40]:40s}   (파일킷 결과 없음)")
        else:
            print(f"{name[:40]:40s} {s['IoU']:6.3f} {s['edge_err']:9.4f} {s['width']:6.1f} {s['halo']:6.1f}")
    if valid:
        mean = {k: np.nanmean([s[k] for s in valid]) for k in valid[0]}
        print(f"{'평균 (' + str(len(valid)) + '장)':40s} {mean['IoU']:6.3f} {mean['edge_err']:9.4f} {mean['width']:6.1f} {mean['halo']:6.1f}")
        print(f"IoU 0.9 미만(피사체를 다르게 잡음): {sum(s['IoU'] < 0.9 for s in valid)}장")


if __name__ == "__main__":
    main()
