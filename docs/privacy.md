---
title: 개인정보 처리방침 · Privacy Policy
permalink: /privacy/
---

# 파일킷 개인정보 처리방침

**시행일: 2026년 12월 18일** (이전 버전: 2026년 12월 7일, 2026년 9월 29일)

파일킷(이하 "앱", 이전 이름: 파일패널)은 파일 변환·배경 제거·고화질 변환을 제공하는 macOS 앱입니다. 이 방침은 앱이 사용자의 정보를 어떻게 다루는지 설명합니다.

## 요약

- 앱은 **개인정보를 수집하지 않습니다.**
- 파일 변환, 배경 제거, 고화질 변환, 글자 인식(OCR)은 모두 **사용자의 Mac 안에서만** 이루어집니다.
- 앱은 **인터넷에 연결하지 않습니다.** 네트워크 기능이 없고, 네트워크 권한도 요청하지 않습니다.
- 광고, 분석 도구, 제3자 SDK를 사용하지 않으며 **사용자를 추적하지 않습니다.**

## 1. 수집하는 정보

앱은 이름, 이메일, 연락처, 위치, 기기 식별자, 사용 기록 등 **어떠한 개인정보도 수집·저장·전송하지 않습니다.** 개발자는 앱을 통해 사용자의 정보를 받지 않습니다.

## 2. 파일 처리

- 사용자가 직접 선택하거나 앱에 끌어다 놓은 파일만 읽습니다.
- 결과 파일은 사용자가 설정한 저장 위치에만 저장합니다. 저장 위치는 처음 변환할 때 사용자가 폴더 선택 창에서 직접 고르며, 앱은 그 폴더에만 접근합니다.
- 파일과 그 내용은 기기 밖으로 전송되지 않으며, 개발자를 포함한 누구에게도 공유되지 않습니다.
- 변환 중 필요한 임시 파일은 앱 전용 임시 폴더에 만들고, 작업이 끝나면 바로 삭제합니다.
- 앱은 macOS **App Sandbox** 안에서 실행되어, 사용자가 허락한 파일과 폴더 외에는 접근할 수 없습니다.

## 3. 기기 안에서 동작하는 지능형 기능

다음 기능은 Apple이 macOS에 내장한 기술(Vision, VideoToolbox)로 **기기 안에서만** 처리되며, 이미지나 글자 내용이 외부로 전송되지 않습니다.

- **배경 제거**: 사진에서 피사체를 분리해 배경을 투명하게 만듭니다.
- **고화질 변환**: 이미지 해상도를 2배·4배로 키웁니다.
- **글자 인식(OCR)**: 스캔한 PDF를 문서로 변환할 때 페이지 이미지에서 글자와 표를 읽습니다.

고화질 변환을 더 선명하게 하는 AI 모델은, 사용자가 설정에서 **'내려받기'를 직접 누른 경우에만** macOS가 Apple 서버에서 내려받습니다. 이 과정은 macOS가 처리하며, 사용자의 파일이나 개인정보는 전송되지 않습니다.

## 4. 단축키와 입력 모니터링 권한

- 일반 단축키(예: ⌃⌥Space, F5)는 macOS에 키 하나를 예약하는 방식이라 **별도 권한이 필요 없습니다.**
- 사용자가 **보조키 하나만**(예: ⌃) 단축키로 지정한 경우에만, macOS의 **'입력 모니터링'** 권한을 요청합니다. 앱은 이 권한으로 **해당 보조키가 단독으로 눌렸다 떼어졌는지만** 확인하며, 사용자가 입력한 글자나 내용은 읽거나 저장하거나 전송하지 않습니다.
- 이 권한은 언제든 시스템 설정 → 개인정보 보호 및 보안 → 입력 모니터링에서 끌 수 있습니다.

## 5. 기기에만 저장되는 설정

앱의 사용 편의를 위해 다음 **설정값만** 사용자의 Mac 안(앱 전용 저장 공간)에 저장합니다. 이 값들은 외부로 전송되지 않으며 개인을 식별하는 정보가 아닙니다.

| 설정 | 용도 |
|---|---|
| 가장자리 탭 위치 (왼쪽/오른쪽, 세로 위치) | 탭을 사용자가 둔 자리에 다시 표시 |
| 탭을 표시할 모니터 | 여러 모니터 중 사용자가 고른 화면에 표시 |
| 가장자리 탭·메뉴 막대 아이콘 표시 여부 | 사용자가 켜고 끈 상태 유지 |
| 저장 위치 (폴더 접근 권한 북마크) | 사용자가 고른 폴더에 매번 묻지 않고 저장 |
| 마지막으로 쓴 기능·고화질 배율 | 다음에 같은 기능으로 바로 시작 |
| 단축키 설정 | 사용자가 지정한 단축키 유지 |
| "로그인 시 자동으로 열기" 안내를 보여줬는지 | 안내 창을 한 번만 보여주기 위함 |

## 6. 로그인 시 자동 실행

"로그인 시 자동으로 열기"는 기본적으로 꺼져 있으며, **사용자가 동의하거나 설정에서 직접 켤 때만** macOS 로그인 항목에 등록됩니다. 언제든 앱의 설정 또는 macOS 시스템 설정 → 일반 → 로그인 항목에서 끌 수 있습니다.

## 7. Apple이 처리하는 정보

앱은 Apple의 App Store를 통해 배포됩니다. 앱 다운로드, 결제, 업데이트 등과 관련된 정보는 Apple이 [Apple 개인정보 처리방침](https://www.apple.com/kr/legal/privacy/)에 따라 처리합니다.
사용자가 macOS 설정에서 "앱 개발자와 공유"를 켠 경우에 한해, Apple이 충돌 기록 등 **개인을 식별할 수 없는 진단 정보**를 개발자에게 제공할 수 있습니다. 이는 앱의 안정성 개선에만 사용합니다.

## 8. 정보의 보관 및 삭제

앱은 개인정보를 수집하지 않으므로 보관하거나 삭제할 개인정보가 없습니다.
기기에 저장된 설정값은 앱을 삭제하면 함께 삭제되며, 남아 있는 경우 `~/Library/Containers/com.carryhoon.filepanel` 폴더를 지우면 모두 삭제됩니다.

## 9. 아동의 개인정보

앱은 누구의 개인정보도 수집하지 않으며, 만 14세 미만 아동의 개인정보도 수집하지 않습니다.

## 10. 방침의 변경

이 방침이 변경되면 이 페이지에 변경 내용과 시행일을 게시합니다. 앱이 개인정보를 수집하는 방식이 바뀌는 경우, 앱 업데이트 전에 이 페이지를 먼저 갱신합니다.

- 2026년 12월 18일: 기본 저장 위치(다운로드 폴더)와 다운로드 폴더 접근 권한 삭제. 저장 위치는 처음 변환할 때 사용자가 직접 선택
- 2026년 12월 7일: 앱 이름 변경(파일패널 → 파일킷), 배경 제거·고화질 변환·글자 인식, 기본 저장 위치(다운로드 폴더), 단축키와 입력 모니터링 권한 내용 추가

## 11. 문의

개인정보 처리방침에 관한 문의는 아래로 남겨 주세요.

- GitHub Issues: <https://github.com/carryHoon/filepanel/issues>

---

# FileKit Privacy Policy

**Effective date: December 18, 2026** (previous versions: December 7, 2026; September 29, 2026)

FileKit ("the app", formerly FilePanel) is a macOS app for file conversion, background removal, and image upscaling. This policy explains how the app handles your information.

## Summary

- The app **does not collect any personal data.**
- File conversion, background removal, upscaling, and text recognition (OCR) all happen **locally on your Mac.**
- The app **does not connect to the internet.** It has no networking features and does not request network access.
- The app uses no advertising, analytics, or third-party SDKs, and **does not track you.**

## 1. Information we collect

The app does not collect, store, or transmit any personal information, including names, email addresses, contacts, location, device identifiers, or usage data. The developer receives no information about you through the app.

## 2. How files are handled

- The app only reads files that you explicitly select or drag into it.
- Results are saved only to the save location you set. You choose this folder in a folder picker the first time you convert, and the app accesses only that folder.
- Your files and their contents never leave your device and are not shared with anyone, including the developer.
- Temporary files needed during processing are created in the app's own temporary folder and deleted as soon as the work finishes.
- The app runs in the macOS **App Sandbox** and cannot access any files or folders other than those you grant it.

## 3. On-device intelligent features

The following features use technologies built into macOS by Apple (Vision, VideoToolbox) and run **entirely on your device**. No image or text content is sent anywhere.

- **Background removal**: separates the subject of a photo and makes the background transparent.
- **Upscaling**: enlarges images 2× or 4×.
- **Text recognition (OCR)**: reads text and tables from page images when converting scanned PDFs to documents.

An optional AI model that makes upscaling sharper is downloaded by macOS from Apple's servers **only if you click "Download" in Settings**. macOS handles this download, and none of your files or personal information is transmitted.

## 4. Shortcuts and Input Monitoring

- Regular shortcuts (e.g. ⌃⌥Space, F5) reserve a single key combination with macOS and **require no permission.**
- Only if you choose **a single modifier key** (e.g. ⌃) as the shortcut does the app request macOS **Input Monitoring** permission. The app uses it **only to detect whether that modifier key was pressed and released on its own**. It does not read, store, or transmit anything you type.
- You can turn this permission off at any time in System Settings → Privacy & Security → Input Monitoring.

## 5. Settings stored on your device

To remember your preferences, the app stores only the following **settings** in its own storage on your Mac. They are never transmitted and do not identify you.

- Position of the edge tab (left/right edge, vertical position)
- Which display shows the tab
- Whether the edge tab and the menu bar icon are shown
- Save location (a folder access bookmark)
- The last used tool and upscale factor
- Your shortcut setting
- Whether the "Open at login" prompt has been shown

## 6. Open at login

"Open at login" is off by default. The app registers itself as a login item **only if you agree** in the first-launch prompt or turn it on in Settings. You can turn it off at any time in the app's Settings or in macOS System Settings → General → Login Items.

## 7. Information processed by Apple

The app is distributed through Apple's App Store. Information related to downloads, purchases, and updates is processed by Apple under the [Apple Privacy Policy](https://www.apple.com/legal/privacy/).
Only if you have enabled "Share with app developers" in macOS settings, Apple may provide the developer with **non-identifying diagnostic information** such as crash reports, which is used solely to improve the app's stability.

## 8. Retention and deletion

Because the app collects no personal data, there is no personal data to retain or delete.
Settings stored on your device are removed when you delete the app. If any remain, deleting the `~/Library/Containers/com.carryhoon.filepanel` folder removes them completely.

## 9. Children's privacy

The app does not collect personal data from anyone, including children.

## 10. Changes to this policy

If this policy changes, the updated version and its effective date will be posted on this page. If the way the app handles data ever changes, this page will be updated before the app update is released.

- December 18, 2026: removed the default save location (Downloads) and Downloads folder access. You now choose the save folder the first time you convert.
- December 7, 2026: renamed the app (FilePanel → FileKit); added background removal, upscaling, text recognition, the default save location (Downloads), and shortcuts with Input Monitoring.

## 11. Contact

For questions about this policy, please contact us via:

- GitHub Issues: <https://github.com/carryHoon/filepanel/issues>
