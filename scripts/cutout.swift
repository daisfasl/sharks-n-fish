// Cuts the person out of a normal photo using macOS's built-in subject lifting
// (the same thing as Finder's "Remove Background"). Mac only, macOS 14+.
//
//   npm run cutout -- ~/Downloads/priya.jpg priya
//   -> photos/priya.png  (transparent background, ready for the site)
//
// - keeps only the biggest person, so strangers in the background are dropped
// - if it can see a face, crops to head and shoulders around it
//   (otherwise scripts/photos.mjs crops from the top at build time)
import AppKit
import CoreImage
import Vision

let args = CommandLine.arguments
guard args.count == 3 else {
  print("usage: npm run cutout -- <photo.jpg|png|heic|webp> <player-id>")
  exit(1)
}
let input = URL(fileURLWithPath: (args[1] as NSString).expandingTildeInPath)
let output = URL(fileURLWithPath: "photos/\(args[2].lowercased()).png")

guard let image = CIImage(contentsOf: input, options: [.applyOrientationProperty: true]) else {
  print("! couldn't open \(input.path)")
  exit(1)
}

/// Label of the instance covering the most pixels in Vision's instance mask.
func biggestInstance(_ mask: CVPixelBuffer) -> Int {
  CVPixelBufferLockBaseAddress(mask, .readOnly)
  defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
  let w = CVPixelBufferGetWidth(mask), h = CVPixelBufferGetHeight(mask)
  let row = CVPixelBufferGetBytesPerRow(mask)
  let base = CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to: UInt8.self)
  var counts = [Int](repeating: 0, count: 256)
  for y in 0..<h { for x in 0..<w { counts[Int(base[y * row + x])] += 1 } }
  counts[0] = 0 // background
  return counts.indices.max { counts[$0] < counts[$1] } ?? 1
}

let handler = VNImageRequestHandler(ciImage: image)
let subject = VNGenerateForegroundInstanceMaskRequest()
let faces = VNDetectFaceRectanglesRequest()
do {
  try handler.perform([subject, faces])
  guard let result = subject.results?.first, !result.allInstances.isEmpty else {
    print("! couldn't find a person in \(input.lastPathComponent). Try a photo with a plainer background.")
    exit(1)
  }
  let keep = biggestInstance(result.instanceMask)
  let masked = try result.generateMaskedImage(ofInstances: IndexSet(integer: keep), from: handler, croppedToInstancesExtent: false)
  var out = CIImage(cvPixelBuffer: masked)
  let full = out.extent

  // head-and-shoulders crop around the biggest face (CoreImage's origin is bottom-left)
  if let face = faces.results?.max(by: { $0.boundingBox.width < $1.boundingBox.width }) {
    let b = face.boundingBox
    let f = CGRect(x: b.minX * full.width, y: b.minY * full.height, width: b.width * full.width, height: b.height * full.height)
    let width = f.width * 3.6
    let top = f.maxY + f.height * 1.3      // room for hair
    let bottom = f.minY - f.height * 1.9   // down to the chest
    let crop = CGRect(x: f.midX - width / 2, y: bottom, width: width, height: top - bottom).intersection(full)
    out = out.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
    print("  face found, cropped to head and shoulders")
  } else {
    print("  no face found, keeping the whole person (cropped from the top at build time)")
  }

  try FileManager.default.createDirectory(atPath: "photos", withIntermediateDirectories: true)
  try CIContext().writePNGRepresentation(
    of: out, to: output, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
  print("✓ \(input.lastPathComponent) -> \(output.relativePath)")
} catch {
  print("! \(error.localizedDescription)")
  exit(1)
}
