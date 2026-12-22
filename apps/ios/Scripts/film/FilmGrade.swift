import CoreImage

/// The grading of the spec mock's films (`filmGrade` in apps/spec), with the arithmetic of the CSS
/// filter functions: every step works on the sRGB values as they are, not on linear light, and is
/// clamped before the next one. `FilmRaster.context` works in sRGB for the same reason.
enum FilmGrade {
  struct Step {
    /// What each of red, green and blue takes from the red, green and blue before the step.
    let rows: [SIMD3<Double>]
    var bias = 0.0

    func apply(_ color: SIMD3<Double>) -> SIMD3<Double> {
      let graded = SIMD3(
        (rows[0] * color).sum(), (rows[1] * color).sum(), (rows[2] * color).sum())
      return (graded + bias).clamped(lowerBound: .zero, upperBound: .one)
    }

    func apply(_ image: CIImage) -> CIImage {
      func vector(_ row: SIMD3<Double>) -> CIVector { CIVector(x: row.x, y: row.y, z: row.z, w: 0) }
      return
        image
        .applyingFilter(
          "CIColorMatrix",
          parameters: [
            "inputRVector": vector(rows[0]),
            "inputGVector": vector(rows[1]),
            "inputBVector": vector(rows[2]),
            "inputBiasVector": CIVector(x: bias, y: bias, z: bias, w: 0),
          ]
        )
        .applyingFilter("CIColorClamp")
    }
  }

  /// One grading over all the films, then a little more for the ones lit brighter.
  static func steps(card: Int) -> [Step] {
    let common = [saturate(0.86), sepia(0.1), contrast(1.04), brightness(0.96)]
    switch card {
    case 0: return common
    case 1: return common + [brightness(0.86), contrast(1.06)]
    default: return common + [brightness(0.9), contrast(1.05)]
    }
  }

  static func apply(_ image: CIImage, card: Int) -> CIImage {
    steps(card: card).reduce(image) { $1.apply($0) }
  }

  static func apply(_ color: SIMD3<Double>, card: Int) -> SIMD3<Double> {
    steps(card: card).reduce(color) { $1.apply($0) }
  }

  private static func saturate(_ amount: Double) -> Step {
    mix(
      [SIMD3(0.213, 0.715, 0.072), SIMD3(0.213, 0.715, 0.072), SIMD3(0.213, 0.715, 0.072)], amount)
  }

  private static func sepia(_ amount: Double) -> Step {
    mix(
      [SIMD3(0.393, 0.769, 0.189), SIMD3(0.349, 0.686, 0.168), SIMD3(0.272, 0.534, 0.131)],
      1 - amount)
  }

  private static func contrast(_ amount: Double) -> Step {
    var step = brightness(amount)
    step.bias = 0.5 - 0.5 * amount
    return step
  }

  private static func brightness(_ amount: Double) -> Step {
    Step(rows: [SIMD3(amount, 0, 0), SIMD3(0, amount, 0), SIMD3(0, 0, amount)])
  }

  /// The color as it is by `kept`, and the rest of it through `rows`.
  private static func mix(_ rows: [SIMD3<Double>], _ kept: Double) -> Step {
    let same = brightness(kept).rows
    return Step(rows: rows.indices.map { same[$0] + rows[$0] * (1 - kept) })
  }
}
