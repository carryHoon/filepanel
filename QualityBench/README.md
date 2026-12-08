# 품질 테스트 (QualityBench)

파일킷 기능의 품질이 타 플랫폼(Canva 등)과 같거나 그 이상인지 숫자로 확인하는 도구입니다.
앱 빌드에는 포함되지 않습니다.

## 테스트 이미지

- 위키미디어 커먼즈의 **CC0** 사진만 씁니다 (파일별 라이선스를 다시 확인해서 받습니다).
- 출처와 라이선스는 `manifest.json`에 있고, 이미지 파일 자체는 git에 올리지 않습니다.

```bash
python3 fetch_images.py --pick    # manifest.json 의 사진을 images/ 로 받기
python3 fetch_images.py           # (세트를 새로 고를 때) 후보를 candidates/ 로 받기
```

## 배경 제거 비교 순서

1. **파일킷 결과 만들기** — 앱의 실제 코드로 처리합니다. 결과는 커밋별 폴더에 쌓여서 이전 버전과도 비교할 수 있습니다.
   ```bash
   ./run.sh removeBackground        # → results/filekit-<커밋>/removeBackground/
   ```
2. **Canva 결과 받기** — `images/`의 사진을 Canva 배경 제거에 직접 올리고, PNG로 받아
   `results/canva/`에 **원본과 같은 이름**(확장자만 .png)으로 저장합니다.
   (외부 서비스에 올리는 단계라 사람이 직접 합니다.)
3. **채점**
   ```bash
   python3 score.py results/filekit-<커밋>/removeBackground results/canva --sheet
   ```
   `--sheet`를 붙이면 `sheets/`에 원본 | Canva | 파일킷 비교 이미지가 생깁니다.

## 점수 읽는 법

| 점수 | 뜻 | 좋은 값 |
|---|---|---|
| IoU | 피사체 영역이 기준과 얼마나 겹치는지. 낮으면 피사체를 다르게 잡은 것 | 1에 가까울수록 |
| edge_err | 경계 주변의 평균 투명도 오차 | 0에 가까울수록 |
| width | 반투명 가장자리 두께(px). 크면 흐릿함 | 기준과 비슷하게 |
| halo | 반투명 가장자리에 원래 배경색이 비치는 비율(%). 흰 테두리 등 | 낮을수록 |

참고 (2026-12-08, Apple 이미지 1장, Canva 기준): 이전 방식 edge_err 0.112 · width 12.8 · halo 39.9% → 개선 후 0.021 · 2.7 · 0.7%

## 고화질 변환

```bash
./run.sh upscale2    # 또는 upscale4
```
