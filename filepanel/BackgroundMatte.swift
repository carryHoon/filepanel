import Accelerate
import CoreImage
import Foundation
import simd

/// Vision이 만든 피사체 마스크를 원본 픽셀에 맞게 다듬어 배경을 지운다.
///
/// Vision 마스크는 이미지 크기와 상관없이 512×512로 만들어진 뒤 늘어나서, 큰 사진일수록 가장자리가
/// 계단처럼 흐리고 원래 배경색(흰 테두리 등)이 남는다. 그래서 AI 모델 없이 원본 픽셀만으로 경계를 다시 계산한다.
/// 1. 마스크가 확실한 안쪽·바깥쪽에서 가까운 전경색과 배경색을 구하고
/// 2. 경계 부근 픽셀마다 '배경색에서 얼마나 벗어났는지'로 투명도를 다시 정한 뒤
/// 3. 가는 줄무늬를 중앙값으로 지우고
/// 4. 반투명 가장자리의 색을 바로 안쪽 전경색으로 바꿔 배경색이 비치지 않게 한다.
/// 배경이 복잡하거나 전경·배경 색이 비슷해 판단하기 어려운 곳은 Vision 마스크를 그대로 쓴다.
nonisolated enum BackgroundMatte {
    /// 직접 계산하는 최대 픽셀 수 (약 1200만, 아이폰 12MP·4K까지). 이보다 큰 사진은 줄여서 계산하고 결과만 원래 크기로 늘린다.
    private static let maxWorkingPixels = 4096 * 3072

    // 경계 판단 기준 (0~1 sRGB 색 거리)
    /// 배경색에서 전경·배경 색 차이의 이만큼 벗어나면 완전히 불투명으로 본다. 작을수록 가장자리가 날카롭다.
    private static let opaqueFraction: Float = 0.35
    /// 전경·배경 색 차이가 이 범위보다 작으면 색으로 구분할 수 없다고 보고 Vision 마스크를 쓴다
    private static let contrastRange: ClosedRange<Float> = 0.03...0.10
    /// 배경 얼룩(표준편차)이 이 범위보다 크면 배경색 추정을 믿지 않는다
    private static let backgroundNoiseRange: ClosedRange<Float> = 0.02...0.05

    private static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])

    /// 원본 이미지와 같은 크기의 Vision 마스크로 배경을 지운 이미지를 만든다
    static func cutout(_ image: CIImage, mask: CIImage) -> CIImage? {
        let extent = image.extent
        guard extent.width >= 1, extent.height >= 1,
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        // 큰 사진은 줄여서 계산한다
        let scale = min(1, (Double(maxWorkingPixels) / Double(extent.width * extent.height)).squareRoot())
        let width = max(Int((extent.width * scale).rounded()), 1)
        let height = max(Int((extent.height * scale).rounded()), 1)
        let sx = CGFloat(width) / extent.width
        let sy = CGFloat(height) / extent.height
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)

        let workingImage = scale < 1
            ? image.clampedToExtent()
                .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: sx, kCIInputAspectRatioKey: sy / sx])
            : image
        let workingMask = mask
            .transformed(by: CGAffineTransform(scaleX: extent.width / mask.extent.width * sx,
                                               y: extent.height / mask.extent.height * sy))

        // 원본 색(0~1 sRGB)과 마스크를 픽셀 배열로 읽는다
        var rgba = [Float](repeating: 0, count: width * height * 4)
        context.render(workingImage, toBitmap: &rgba, rowBytes: width * 16, bounds: bounds, format: .RGBAf, colorSpace: sRGB)
        var maskValues = [Float](repeating: 0, count: width * height)
        context.render(workingMask, toBitmap: &maskValues, rowBytes: width * 4, bounds: bounds, format: .Rf, colorSpace: nil)

        let result = refine(rgba: rgba, mask: maskValues, width: width, height: height)

        // 계산 결과를 원래 크기로 되돌려 원본에 입힌다
        func upscaled(_ small: CIImage) -> CIImage {
            guard scale < 1 else { return small }
            return small.clampedToExtent()
                .transformed(by: CGAffineTransform(scaleX: 1 / sx, y: 1 / sy))
                .cropped(to: extent)
        }
        let size = CGSize(width: width, height: height)
        func ciImage(_ values: [Float], format: CIFormat, colorSpace: CGColorSpace?) -> CIImage {
            let channels = format == .RGBAf ? 4 : 1
            let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
            return CIImage(bitmapData: data, bytesPerRow: width * channels * 4, size: size, format: format, colorSpace: colorSpace)
        }
        let alpha = upscaled(ciImage(result.alpha, format: .Rf, colorSpace: nil))
        let edgeWeight = upscaled(ciImage(result.edgeWeight, format: .Rf, colorSpace: nil))
        let edgeColor = upscaled(ciImage(result.edgeColor, format: .RGBAf, colorSpace: sRGB))

        // 반투명 가장자리는 안쪽 전경색으로 바꾸고, 다듬은 투명도를 입힌다
        let decontaminated = edgeColor.applyingFilter("CIBlendWithRedMask", parameters: [
            kCIInputBackgroundImageKey: image,
            kCIInputMaskImageKey: edgeWeight,
        ])
        let clear = CIImage(color: .clear).cropped(to: extent)
        return decontaminated.applyingFilter("CIBlendWithRedMask", parameters: [
            kCIInputBackgroundImageKey: clear,
            kCIInputMaskImageKey: alpha,
        ]).cropped(to: extent)
    }

    // MARK: - 경계 다듬기

    private struct Refined {
        /// 다듬은 투명도
        var alpha: [Float]
        /// 가장자리 색 교체 정도 (0 = 원본 색, 1 = 안쪽 전경색)
        var edgeWeight: [Float]
        /// 가장자리에 쓸 안쪽 전경색 (RGBA)
        var edgeColor: [Float]
    }

    private static func refine(rgba: [Float], mask: [Float], width: Int, height: Int) -> Refined {
        let count = width * height
        // 색은 알파를 뺀 값으로 쓴다 (투명한 원본 대비). 거의 투명한 픽셀은 색이 의미 없으니 0으로 나누지만 않게 한다.
        var opacity = [Float](repeating: 0, count: count)
        var minimumOpacity: Float = 0.001
        vDSP_vthr(rgba.withUnsafeBufferPointer { $0.baseAddress! + 3 }, 4, &minimumOpacity, &opacity, 1, vDSP_Length(count))
        func channel(_ offset: Int) -> [Float] {
            var values = [Float](repeating: 0, count: count)
            rgba.withUnsafeBufferPointer { source in
                vDSP_vdiv(opacity, 1, source.baseAddress! + offset, 4, &values, 1, vDSP_Length(count))
            }
            return values
        }
        let red = channel(0), green = channel(1), blue = channel(2)

        // Vision 마스크의 흐린 폭은 원본이 512px보다 얼마나 큰지에 비례한다
        let longSide = max(width, height)
        let band = max(3, Int((Double(longSide) / 512 * 2.2).rounded()))
        let medianRadius = min(max(Int((Double(longSide) / 1300).rounded()), 1), 3)
        let unit = Double(band) / 16
        let statRadii = [8, 24, 64, 160].map { max(Int((Double($0) * unit).rounded()), 1) }
        let colorRadii = [3, 8, 20].map { max(Int((Double($0) * unit).rounded()), 1) }

        // 1. 경계에서 band 픽셀 이상 떨어진 곳만 확실한 전경·배경으로 본다
        let notForeground = isBelow(mask, 0.95)
        let notBackground = vDSP.add(1, vDSP.negative(isBelow(mask, 0.05)))
        let nearNotForeground = boxMean(notForeground, width: width, height: height, radius: band)
        let nearNotBackground = boxMean(notBackground, width: width, height: height, radius: band)
        var alpha = [Float](repeating: 0, count: count)
        var unknown: [Int] = []
        var foregroundWeight = [Float](repeating: 0, count: count)
        var backgroundWeight = [Float](repeating: 0, count: count)
        for i in 0..<count {
            if nearNotForeground[i] == 0 {
                alpha[i] = 1
                foregroundWeight[i] = 1
            } else if nearNotBackground[i] == 0 {
                backgroundWeight[i] = 1
            } else {
                unknown.append(i)
            }
        }
        guard !unknown.isEmpty else {
            return Refined(alpha: alpha, edgeWeight: [Float](repeating: 0, count: count), edgeColor: rgba)
        }

        // 2. 경계 픽셀마다 가까운 전경색·배경색
        let channels = [red, green, blue]
        let foreground = localMeans(channels, weight: foregroundWeight, radii: statRadii, at: unknown,
                                    width: width, height: height, withSpread: false)
        let background = localMeans(channels, weight: backgroundWeight, radii: statRadii, at: unknown,
                                    width: width, height: height, withSpread: true)

        // 3. 배경색에서 벗어난 정도로 투명도를 다시 정한다
        for (n, i) in unknown.enumerated() {
            let pixel = SIMD3(red[i], green[i], blue[i])
            let f = foreground.mean[n], b = background.mean[n]
            let contrast = simd_length(f - b)
            let distance = simd_length(pixel - b)
            let colorAlpha = min(distance / max(opaqueFraction * contrast, 0.001), 1)
            var confidence = ramp(contrast, contrastRange) * (1 - ramp(background.spread[n], backgroundNoiseRange))
            if !foreground.found[n] || !background.found[n] { confidence = 0 }
            alpha[i] = confidence * colorAlpha + (1 - confidence) * mask[i]
        }

        // 4. 가는 줄무늬를 지운다
        alpha = medianFiltered(alpha, at: unknown, width: width, height: height, radius: medianRadius)

        // 5. 바깥 배경과 이어지지 않은 투명한 곳은 피사체 안쪽이다 (배경과 같은 색인 검은 베젤 등) → Vision 마스크로 되돌린다
        restoreEnclosedHoles(&alpha, mask: mask, unknown: unknown, background: backgroundWeight, width: width, height: height)

        // 6. 반투명 가장자리는 바로 안쪽 전경색을 쓴다
        var edgeWeight = [Float](repeating: 0, count: count)
        var edgeColor = rgba
        let partial = unknown.filter { alpha[$0] > 0 && alpha[$0] < 0.9 }
        if !partial.isEmpty {
            let opaque = vDSP.add(1, vDSP.negative(isBelow(alpha, 0.9)))
            let inner = localMeans(channels, weight: opaque, radii: colorRadii, at: partial,
                                   width: width, height: height, withSpread: false)
            for (n, i) in partial.enumerated() where inner.found[n] {
                edgeWeight[i] = 1 - smoothstep(alpha[i], 0.3, 0.9)
                edgeColor[i * 4] = inner.mean[n].x
                edgeColor[i * 4 + 1] = inner.mean[n].y
                edgeColor[i * 4 + 2] = inner.mean[n].z
                edgeColor[i * 4 + 3] = 1
            }
        }
        return Refined(alpha: alpha, edgeWeight: edgeWeight, edgeColor: edgeColor)
    }

    /// 지정한 픽셀마다 주변에서 weight가 1인 픽셀들의 평균색(과 얼룩 정도)을 구한다.
    /// 가까운 반경부터 찾고, 주변에 해당 픽셀이 없으면 반경을 넓힌다.
    private static func localMeans(_ channels: [[Float]], weight: [Float], radii: [Int], at indices: [Int],
                                   width: Int, height: Int, withSpread: Bool)
        -> (mean: [SIMD3<Float>], spread: [Float], found: [Bool]) {
        var mean = [SIMD3<Float>](repeating: .zero, count: indices.count)
        var spread = [Float](repeating: 0, count: indices.count)
        var found = [Bool](repeating: false, count: indices.count)
        var remaining = indices.count

        let weighted = channels.map { vDSP.multiply($0, weight) }
        let squares: [Float]? = withSpread
            ? vDSP.multiply(vDSP.add(vDSP.add(vDSP.square(channels[0]), vDSP.square(channels[1])), vDSP.square(channels[2])), weight)
            : nil

        for radius in radii where remaining > 0 {
            let total = boxMean(weight, width: width, height: height, radius: radius)
            let sums = weighted.map { boxMean($0, width: width, height: height, radius: radius) }
            let squareSum = squares.map { boxMean($0, width: width, height: height, radius: radius) }
            for (n, i) in indices.enumerated() where !found[n] && total[i] > 0.02 {
                let m = SIMD3(sums[0][i], sums[1][i], sums[2][i]) / total[i]
                mean[n] = m
                if let squareSum {
                    spread[n] = max(squareSum[i] / total[i] - simd_length_squared(m), 0).squareRoot()
                }
                found[n] = true
                remaining -= 1
            }
        }
        return (mean, spread, found)
    }

    /// 지정한 픽셀만 (2r+1)² 중앙값으로 바꾼다. 경계 픽셀이 수십만 개라 여러 코어로 나눠 처리한다.
    private static func medianFiltered(_ values: [Float], at indices: [Int], width: Int, height: Int, radius: Int) -> [Float] {
        var result = values
        let side = radius * 2 + 1
        let chunkCount = min(max(ProcessInfo.processInfo.activeProcessorCount, 1) * 4, indices.count)
        values.withUnsafeBufferPointer { values in
            result.withUnsafeMutableBufferPointer { destination in
                indices.withUnsafeBufferPointer { indices in
                    // 읽기는 원본에서만, 쓰기는 묶음마다 서로 다른 픽셀에만 하므로 동시에 접근해도 겹치지 않는다
                    nonisolated(unsafe) let source = values
                    nonisolated(unsafe) let targets = indices
                    nonisolated(unsafe) let output = destination
                    DispatchQueue.concurrentPerform(iterations: chunkCount) { chunk in
                        var window = [Float](repeating: 0, count: side * side)
                        let start = targets.count * chunk / chunkCount
                        let end = targets.count * (chunk + 1) / chunkCount
                        for i in targets[start..<end] {
                            let x = i % width, y = i / width
                            var k = 0
                            for dy in -radius...radius {
                                let row = min(max(y + dy, 0), height - 1) * width
                                for dx in -radius...radius {
                                    window[k] = source[row + min(max(x + dx, 0), width - 1)]
                                    k += 1
                                }
                            }
                            vDSP.sort(&window, sortOrder: .ascending)
                            output[i] = window[side * side / 2]
                        }
                    }
                }
            }
        }
        return result
    }

    /// 확실한 배경에서 출발해 조금이라도 투명한(알파 0.8 미만) 경계 픽셀을 따라 퍼져 나가고, 닿지 못한 픽셀은 Vision 마스크 값으로 되돌린다.
    /// 피사체 속 진짜 구멍은 Vision이 이미 배경으로 표시하므로 그 안에서 출발해 그대로 남는다.
    private static func restoreEnclosedHoles(_ alpha: inout [Float], mask: [Float], unknown: [Int], background: [Float],
                                             width: Int, height: Int) {
        // 0: 해당 없음, 1: 아직 못 닿은 투명 경계 픽셀, 2: 배경과 이어짐
        var state = [UInt8](repeating: 0, count: alpha.count)
        for i in unknown where alpha[i] < 0.8 { state[i] = 1 }
        var queue: [Int] = []
        queue.reserveCapacity(unknown.count)
        func visit(_ j: Int) {
            if state[j] == 1 {
                state[j] = 2
                queue.append(j)
            }
        }
        func neighbors(_ i: Int, _ body: (Int) -> Void) {
            let x = i % width
            if x > 0 { body(i - 1) }
            if x < width - 1 { body(i + 1) }
            if i >= width { body(i - width) }
            if i < alpha.count - width { body(i + width) }
        }
        for i in unknown where state[i] == 1 {
            var touchesBackground = false
            neighbors(i) { if background[$0] == 1 { touchesBackground = true } }
            if touchesBackground { visit(i) }
        }
        var head = 0
        while head < queue.count {
            neighbors(queue[head], visit)
            head += 1
        }
        for i in unknown where state[i] == 1 {
            alpha[i] = max(alpha[i], mask[i])
        }
    }

    // MARK: - 상자 평균

    /// (2r+1)² 정사각형 평균. 이미지 밖은 가장자리 값이 이어진다고 본다.
    /// 세로로 평균 → 전치 → 세로로 평균 → 전치 순서로, 모든 계산을 vDSP 벡터 연산으로 한다.
    private static func boxMean(_ values: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        var vertical = [Float](repeating: 0, count: values.count)
        verticalBoxMean(values, into: &vertical, width: width, height: height, radius: radius)
        var transposed = [Float](repeating: 0, count: values.count)
        vDSP_mtrans(vertical, 1, &transposed, 1, vDSP_Length(width), vDSP_Length(height))
        verticalBoxMean(transposed, into: &vertical, width: height, height: width, radius: radius)
        vDSP_mtrans(vertical, 1, &transposed, 1, vDSP_Length(height), vDSP_Length(width))
        return transposed
    }

    /// 각 열마다 위아래 radius 줄의 평균.
    /// 한 줄씩 더하고 빼며 밀고 내려가므로, Float로 누적하면 수천 줄 뒤 오차가 커져서 합은 Double로 한다.
    private static func verticalBoxMean(_ values: [Float], into output: inout [Float], width: Int, height: Int, radius: Int) {
        let scale = 1 / Double(radius * 2 + 1)
        var rows = [[Double]](repeating: [Double](repeating: 0, count: width), count: 2)
        var sum = [Double](repeating: 0, count: width)
        var scaled = [Double](repeating: 0, count: width)
        values.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                func row(_ y: Int) -> UnsafeBufferPointer<Float> {
                    let start = min(max(y, 0), height - 1) * width
                    return UnsafeBufferPointer(rebasing: source[start..<start + width])
                }
                for y in -radius...radius {
                    vDSP.convertElements(of: row(y), to: &rows[0])
                    vDSP.add(sum, rows[0], result: &scaled)
                    swap(&sum, &scaled)
                }
                for y in 0..<height {
                    vDSP.multiply(scale, sum, result: &scaled)
                    var outputRow = UnsafeMutableBufferPointer(rebasing: destination[y * width..<(y + 1) * width])
                    vDSP.convertElements(of: scaled, to: &outputRow)
                    vDSP.convertElements(of: row(y + radius + 1), to: &rows[0])
                    vDSP.convertElements(of: row(y - radius), to: &rows[1])
                    vDSP.subtract(rows[0], rows[1], result: &scaled)
                    vDSP.add(sum, scaled, result: &rows[0])
                    swap(&sum, &rows[0])
                }
            }
        }
    }

    // MARK: - 보조

    /// 값이 limit보다 작으면 1, 아니면 0
    private static func isBelow(_ values: [Float], _ limit: Float) -> [Float] {
        // vDSP_vlim: limit 이상이면 +1, 아니면 -1
        var limit = limit, one: Float = 1
        var signs = [Float](repeating: 0, count: values.count)
        vDSP_vlim(values, 1, &limit, &one, &signs, 1, vDSP_Length(values.count))
        return vDSP.multiply(-0.5, vDSP.add(-1, signs))
    }

    /// range 아래는 0, 위는 1, 사이는 직선
    private static func ramp(_ value: Float, _ range: ClosedRange<Float>) -> Float {
        min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
    }

    private static func smoothstep(_ value: Float, _ lower: Float, _ upper: Float) -> Float {
        let t = min(max((value - lower) / (upper - lower), 0), 1)
        return t * t * (3 - 2 * t)
    }
}
