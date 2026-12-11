import AppKit
import CoreText
import Darwin
_ = NSApplication.shared
let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
let samples = ["0%", "50%", "100%", "35 °C", "70 °F"]
let color = NSColor(calibratedWhite: 0.36, alpha: 1)
let originalAttributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
let coreAttributes: [NSAttributedString.Key: Any] = [.font: font, NSAttributedString.Key(rawValue: kCTForegroundColorFromContextAttributeName as String): true]
let lines = samples.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0, attributes: coreAttributes)) }
func render(scale: Int, letCoreDraw: Bool, baseline: Double, repeatCount: Int = 1) -> ([UInt8], Double) {
  let width = 250 * scale, height = 28 * scale
  var pixels = [UInt8](repeating: 0, count: width * height * 4)
  var duration = 0.0
  pixels.withUnsafeMutableBytes { buf in
    let ctx = CGContext(data: buf.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width*4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    let start=clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    for _ in 0..<repeatCount {
      ctx.setFillColor(NSColor.white.cgColor)
      ctx.fill(CGRect(x: 0, y: 0, width: 250, height: 28))
      ctx.setFillColor(color.cgColor)
      for (i, label) in samples.enumerated() {
        let x=CGFloat(50*i+2)
        if letCoreDraw {
          ctx.textMatrix = .identity
          ctx.textPosition = CGPoint(x:x, y:4+baseline)
          CTLineDraw(lines[i],ctx)
        } else {
          (label as NSString).draw(at:CGPoint(x:x,y:4), withAttributes:originalAttributes)
        }
      }
    }
    duration=Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)-start)/1_000_000
    NSGraphicsContext.restoreGraphicsState()
  }
  return (pixels,duration)
}
for scale in [1,2] {
  let (original,_) = render(scale:scale,letCoreDraw:false,baseline:0)
  var best=(0.0,Int.max)
  for quarter in -20...60 {
    let off=Double(quarter)/4.0
    let (different,_) = render(scale:scale,letCoreDraw:true,baseline:off)
    let error=zip(original,different).reduce(0) { $0 + abs(Int($1.0)-Int($1.1)) }
    if error<best.1 { best=(off,error) }
  }
  print("scale",scale,"font descender",font.descender,"best offset",best.0,"absolute difference",best.1,"original ink",original.reduce(0){$0+255-Int($1)})
  for mode in [false,true,true,false] {
    let (_,ms)=render(scale:scale,letCoreDraw:mode,baseline:best.0,repeatCount:1600)
    print("1600 repeated five-label draws","cached lines",mode,"CPU ms",ms)
  }
}
