# 파일킷 (FileKit)

**파일 변환 · 배경 제거 · 고화질 변환**을 한곳에서 하는 macOS 파일 올인원 앱입니다. (이전 이름: 파일패널)

단축키를 누르고 파일을 원하는 기능 위에 놓으면 끝. 화면 가장자리 탭이나 메뉴 막대에서도 꺼내 쓸 수 있습니다.

## 주요 기능

- **세 가지 기능 올인원** — 파일 변환, 배경 제거(투명 PNG), 고화질 변환(2배·4배). 마지막에 쓴 기능을 기억
- **단축키 기능 선택** — 어디서든 단축키(기본 ⌃⌥Space)로 마우스 위치에 기능 선택 화면을 띄우고, 파일을 놓거나 1·2·3으로 바로 처리
- **어디서든 꺼내 쓰는 패널** — 화면 왼쪽/오른쪽 가장자리의 탭, 또는 메뉴 막대 아이콘에서 열기
- **저장 위치는 한 번만** — 기본 다운로드 폴더, 설정에서 바꾸면 매번 묻지 않음
- **Word 수준의 PDF 변환** — DOCX의 줄 간격·들여쓰기·글꼴 규칙을 반영, 스캔 PDF는 기기 내 OCR로 문서화
- **자동 형식 인식** — 확장자가 아니라 파일 내용으로 실제 형식을 판별 (이름은 `.png`인데 내용은 WebP인 파일도 정확히)
- **가능한 형식만 제안** — 올린 파일로 만들 수 있는 결과 형식만 메뉴에 표시
- **드래그 앤 드롭** — 탭이나 메뉴 막대 아이콘 위로 파일을 끌고 오면 자동으로 열림
- **Mac다운 디자인** — 라이트/다크 모드, 강조 색, VoiceOver 지원
- **개인정보 보호** — 변환·배경 제거·고화질·OCR 모두 기기 안에서만. 네트워크 연결·데이터 수집 없음, App Sandbox 적용

## 지원 형식

| 구분 | 받는 형식 | 결과 형식 |
|---|---|---|
| 이미지 | PNG, JPG/JPEG, HEIC, HEIF, AVIF, WebP, JPEG XL, TIFF, GIF, BMP, SVG | PNG, JPG, JPEG, HEIC, AVIF, TIFF, GIF, BMP |
| 전문가용 | PSD, JPEG 2000, OpenEXR, TGA, HDR, SGI, PBM, PICT, DICOM, MPO | PSD, JPEG 2000, OpenEXR, TGA, PBM |
| 게임·3D 텍스처 | KTX, KTX2, ASTC, DDS, PVR | KTX, KTX2, ASTC |
| 카메라 RAW | Canon, Nikon, Sony, Fujifilm, Panasonic, Olympus, Leica, DNG 등 | — |
| 아이콘 | ICO, ICNS, CUR | ICO, ICNS (규격 크기 자동 생성) |
| 문서 | PDF(스캔 포함), DOCX, DOC, RTF, RTFD, ODT, TXT, Markdown, HTML, 웹 아카이브 | PDF, DOCX, DOC, RTF, ODT, TXT, HTML, 페이지별 PNG/JPG |

배경 제거와 고화질 변환은 위 이미지 형식 모두에 쓸 수 있습니다.

> 워드 문서 변환은 macOS 내장 문서 엔진에 Word의 줄 간격·들여쓰기 규칙을 더해 처리합니다. 머리글·바닥글, 각주, 도형 등 일부 레이아웃은 원본과 다를 수 있습니다.

## 요구 사항

- macOS 26 이상
- Apple Silicon / Intel Mac

## 빌드

1. Xcode 27 이상에서 `filepanel.xcodeproj`를 엽니다.
2. `filepanel` 스킴을 선택하고 실행(⌘R)합니다.

외부 라이브러리 없이 Apple 프레임워크(SwiftUI, AppKit, ImageIO, PDFKit, Vision, VideoToolbox, Core Image)만 사용합니다.

> 프로젝트·타깃 이름과 번들 ID(`com.carryhoon.filepanel`), 저장소 주소는 App Store 등록과 기존 링크를 유지하기 위해 예전 이름(filepanel) 그대로 둡니다.

## 개인정보 처리방침 · 지원

- [개인정보 처리방침](https://carryhoon.github.io/filepanel/privacy/)
- [지원 페이지](https://carryhoon.github.io/filepanel/)
- 문의 · 버그 제보: [GitHub Issues](https://github.com/carryHoon/filepanel/issues)

---

Copyright © 2026 파일킷. All rights reserved.
