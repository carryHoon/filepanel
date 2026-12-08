#!/bin/zsh
# 앱의 실제 이미지 처리 코드를 테스트 이미지에 돌린다.
# 결과는 results/filekit-<커밋>/<작업>/ 에 저장해서 커밋끼리 비교할 수 있게 한다.
# 사용법: ./run.sh [removeBackground|upscale2|upscale4]   (기본: removeBackground)
set -e
cd "${0:A:h}"
task=${1:-removeBackground}
app=../filepanel
sources=($app/ImageTools.swift $app/ImageConverter.swift $app/ImageFormat.swift $app/BackgroundMatte.swift)
# 이미지 처리 파일에 커밋 안 된 수정이 있으면 폴더 이름에 표시한다
commit=$(git rev-parse --short HEAD)$(git diff --quiet HEAD -- $sources || echo "-dirty")

mkdir -p build
swiftc -parse-as-library -O $sources Runner.swift -o build/Runner

./build/Runner "$task" images "results/filekit-$commit/$task"
echo "→ results/filekit-$commit/$task"
